import Foundation
import TextMouthBase
import TextMouthFeeds

/// Copies made before two devices met keep their local IDs, indexes and packages.
/// Derive aliases from the live subscriptions, so an old app still sees ordinary
/// presence and removal marks. No extra file or second clock is needed.
struct SyncFeedAliases {
    private var owner: [UUID: UUID] = [:]
    /// By the shared writer, all the copies, the writer first and the next one to write after it.
    private var copies: [UUID: [UUID]] = [:]
    /// The same priority for every folder that lists a copy of the same feed.
    private(set) var folders: [UUID: (date: Date, feed: String)] = [:]

    /// The earliest subscription, then the lowest ID, is the shared writer.
    /// A deleted subscription never lends its settings or places to a new one.
    init(_ registers: SyncRegisters) {
        let entries = registers.entries
        var addresses: [String: [(Date, UUID)]] = [:]
        for (key, entry) in entries {
            guard case .feed(let id, .address) = key, entries[.feed(id, .presence)]?.value == .bool(true),
                  let text = entry.value.stringValue, let url = URL(string: text), FeedTransport.isWebAddress(url),
                  let value = entries[.feed(id, .subscribed)]?.value, let date = SyncValueCoding.date(from: value) else { continue }
            addresses[FeedAddress.comparisonKey(url), default: []].append((date, id))
        }
        for subscriptions in addresses.values {
            let group = subscriptions.sorted { ($0.0, $0.1.uuidString) < ($1.0, $1.1.uuidString) }
            guard let (date, first) = group.first else { continue }
            for (_, id) in group {
                guard let value = entries[.feed(id, .folder)]?.value, let folder = SyncValueCoding.uuid(from: value) else { continue }
                let rank = (date, first.uuidString)
                if let earlier = folders[folder], earlier <= rank { continue }
                folders[folder] = rank
            }
            guard group.count > 1 else { continue }
            copies[first] = group.map { $0.1 }
            for (_, id) in group { owner[id] = first }
        }
    }

    /// Earlier copies may have received edits under either ID. Use the ordinary
    /// registers to choose each field, including bookmark removals. Offer each
    /// winner under the local ID so the recorder and the host see the same key.
    /// It replaces the copy's own entry, which it outranks or which spoke for
    /// that copy alone (`isOfOneCopy`).
    func sharing(_ registers: SyncRegisters, with local: Set<UUID> = []) -> SyncRegisters {
        guard !owner.isEmpty else { return registers }
        // Keep the oldest ID for a possible new subscription, and only the
        // other IDs this device holds. Never multiply a catalogue by every copy.
        let targets = copies.mapValues { $0.filter { owner[$0] == $0 || local.contains($0) } }
        var common = SyncRegisters()
        common.merge(registers.entries.values.compactMap { entry in
            guard let id = entry.key.subscription, let first = owner[id], !isOfOneCopy(entry, in: registers) else { return nil }
            return mapped(entry, to: first)
        })
        var shared = registers.entries
        for entry in common.entries.values {
            guard let id = entry.key.subscription else { continue }
            for copy in targets[id, default: []] { if let own = mapped(entry, to: copy) { shared[own.key] = own } }
        }
        return SyncRegisters(entries: shared, throughSeq: registers.throughSeq)
    }

    /// Whether `entry` says something of its own copy alone: that nothing was chosen for it when it was subscribed, or that
    /// it was unsubscribed. Neither is a word against the choice made for another copy, whose played downloads would go by
    /// the global setting then, nor against another subscription, whose new episodes would stay away. Since the copies have
    /// met, taking a choice back and Unsubscribe go to each of them (`sending`).
    private func isOfOneCopy(_ entry: SyncEntry, in registers: SyncRegisters) -> Bool {
        guard case .feed(let id, let field) = entry.key else { return false }
        switch field {
        case .itemPolicy, .deleteAfterPlayed, .listening:
            // `subscribed` never changes, and comes after these in the first record of a feed, which goes by the keys' text.
            guard entry.value == .null, let first = registers.entries[.feed(id, .subscribed)] else { return false }
            return entry.stamp <= first.stamp
        case .unsubscribed: return entry.value != .null
        case .presence, .address, .subscribed, .folder, .speechPlayback, .audioPlayback: return false
        }
    }

    /// Send each changed setting and episode to the copies that stay. An
    /// offline device can be removing the oldest ID at the same time: its
    /// handover cannot include what the listener has just heard elsewhere.
    /// Episode keys alone never bring a deleted subscription back.
    ///
    /// A copy whose removal is among `entries` gets none of it, and leaves what its episodes have in `registers` to the
    /// first of those that stay: a feed can be subscribed again while its old record can't be removed (B381).
    func sending(_ entries: [SyncEntry], over registers: SyncRegisters) -> [SyncEntry] {
        guard !owner.isEmpty else { return entries }
        let staying = { [going = Set(entries.filter { $0.value == .null }.map(\.key))] (id: UUID) in !going.contains(.feed(id, .presence)) }
        var heirs: [UUID: UUID] = [:]
        for group in copies.values { for id in group where !staying(id) { heirs[id] = group.first(where: staying) } }
        let sent = entries.flatMap { entry -> [SyncEntry] in
            guard let id = entry.key.subscription, let first = owner[id] else { return [entry] }
            switch entry.key {
            case .feed(_, .presence), .feed(_, .subscribed): return [entry]
            case .feed(_, let field):
                return copies[first, default: [id]].filter(staying).map { copy in
                    var moved = entry
                    moved.key = .feed(copy, field)
                    return moved
                }
            default: return copies[first, default: [id]].filter(staying).compactMap { mapped(entry, to: $0) }
            }
        }
        // Two local copies can both have an edit of the same episode.
        var all = SyncRegisters()
        all.merge(sent)
        if !heirs.isEmpty {
            all.merge(registers.entries.values.compactMap { entry in
                entry.key.episode.flatMap { heirs[$0.feedID] }.flatMap { mapped(entry, to: $0) }
            })
        }
        return all.entries.values.sorted(byKey: \.key)
    }

    /// Each copy keeps its own identity, subscription date and deletion.
    private func mapped(_ entry: SyncEntry, to id: UUID) -> SyncEntry? {
        var result = entry
        switch entry.key {
        case .feed(_, .presence), .feed(_, .subscribed), .feed(_, .address): return nil
        case .feed(_, let field): result.key = .feed(id, field)
        case .feedItem(let episode, let field):
            result.key = .feedItem(SyncEpisode(feedID: id, digest: episode.digest), field)
        case .feedBookmark(let episode, let mark):
            result.key = .feedBookmark(SyncEpisode(feedID: id, digest: episode.digest), id: mark)
        default: return nil
        }
        return result
    }
}

extension SyncKey {
    /// The subscription behind either a setting or an episode. An episode
    /// alone is never evidence for adding or reviving a feed.
    var subscription: UUID? { feedID ?? episode?.feedID }

    /// Whether this is the mark of an episode deleted with Delete Episode….
    var isEpisodeDeletion: Bool {
        if case .feedItem(_, .deleted) = self { return true }
        return false
    }
}

// SyncFeedValues.swift: how each field of a feed that syncs is read from a
// subscription and written to it (FR56). Pure: no file, no clock. The
// projection reads through these, and the applier reads (to see whether a
// value differs) and writes through them, so one place says what a field is.

/// The feed's own "List and download" choice (FR11) as an entry holds it:
/// the choice's name and its number. `FeedItemPolicy` itself is not
/// `Codable`, and a choice a later TextMouth adds must read as none here.
struct SyncFeedItemPolicyValue: Codable, Equatable, Sendable {
    /// The choice's raw name (`FeedItemPolicy.Choice`).
    var choice: String
    /// How many of the newest entries the choice counts.
    var newestCount: Int

    /// The value of `policy`.
    init(_ policy: FeedItemPolicy) {
        choice = policy.choice.rawValue
        newestCount = policy.newestCount
    }

    /// The policy the value names, or nil for a choice this TextMouth doesn't know.
    var policy: FeedItemPolicy? {
        FeedItemPolicy.Choice(rawValue: choice).map { FeedItemPolicy(choice: $0, newestCount: newestCount) }
    }
}

/// How each field of a feed that syncs is read and written (FR56).
enum SyncFeedValues {
    /// The fields a device lacking the feed makes its record from, besides `presence`.
    static let originFields: [SyncFeedField] = [.address, .subscribed, .folder]

    /// The fields read from the feed alone and written back to it: every field but
    /// `presence` and `folder`, which need the library's folders, and `subscribed`,
    /// which never changes once the record is made.
    static let feedFields: [SyncFeedField] = [
        .address, .unsubscribed, .itemPolicy, .deleteAfterPlayed, .listening, .speechPlayback, .audioPlayback,
    ]

    /// The value of `field` in `feed`. `presence` is `true`, as every feed held is.
    static func value(of field: SyncFeedField, in feed: Feed) -> JSONValue {
        switch field {
        case .presence: return .bool(true)
        case .address: return .string(feed.feedURL.absoluteString)
        case .subscribed: return SyncValueCoding.json(date: feed.subscribedDate)
        case .folder: return SyncValueCoding.id(feed.folderID)
        case .unsubscribed: return SyncValueCoding.json(date: feed.unsubscribedDate)
        case .itemPolicy:
            return feed.itemPolicyOverride.map { SyncValueCoding.json(SyncFeedItemPolicyValue($0)) } ?? .null
        case .deleteAfterPlayed:
            return feed.deleteDownloadsDaysAfterPlayedOverride.map { .integer(Int64($0)) } ?? .null
        case .listening:
            // Standard options are never stored (`FeedCenter.setListeningOptions`), and read as none here too.
            guard let options = feed.listeningOptions, !options.isStandard else { return .null }
            return SyncValueCoding.json(options)
        case .speechPlayback: return SyncPlaybackValues.value(of: .speech, in: feed.playbackScope)
        case .audioPlayback: return SyncPlaybackValues.value(of: .audio, in: feed.playbackScope)
        }
    }

    /// A default standing in for unreadable data travels neither way.
    static func canSync(_ field: SyncFeedField, in feed: Feed) -> Bool {
        switch field {
        case .itemPolicy: return feed.itemPolicyOverride?.unreadable.isEmpty != false
        case .listening: return feed.listeningOptions?.unreadable.isEmpty != false
        case .speechPlayback, .audioPlayback: return SyncPlaybackValues.canSync(feed.playbackScope)
        default: return true
        }
    }

    /// Every synced value of `feeds`, key by key: the feeds' part of a projection
    /// (`SyncProjection.of`), and what the host compares to know whether a change of
    /// the records is one the sync records at all.
    static func values(of feeds: [Feed]) -> [SyncKey: JSONValue] {
        var values: [SyncKey: JSONValue] = [:]
        for feed in feeds {
            for field in SyncFeedField.allCases where canSync(field, in: feed) {
                let key = SyncKey.feed(feed.id, field), value = Self.value(of: field, in: feed)
                // The feed's own voice, speed, and pitch have a key only while they are on.
                if value != .null || SyncPlaybackValues.kind(of: key) == nil { values[key] = value }
            }
        }
        return values
    }

    /// Writes `value` to `field` of `feed`, one of `feedFields`. Returns false,
    /// changing nothing, for a value the field cannot hold (an address that is
    /// no web address, a choice this TextMouth doesn't know) or for a field
    /// the feed alone does not hold.
    @discardableResult
    static func set(_ field: SyncFeedField, to value: JSONValue, in feed: inout Feed) -> Bool {
        switch field {
        case .address:
            guard let text = value.stringValue, let url = URL(string: text), FeedTransport.isWebAddress(url) else { return false }
            feed.feedURL = url
        case .unsubscribed:
            guard let date = optionalDate(value) else { return false }
            feed.unsubscribedDate = date
        case .itemPolicy:
            if value == .null {
                feed.itemPolicyOverride = nil
            } else {
                guard let policy = SyncValueCoding.decode(SyncFeedItemPolicyValue.self, from: value)?.policy else { return false }
                feed.itemPolicyOverride = policy
            }
        case .deleteAfterPlayed:
            if value == .null {
                feed.deleteDownloadsDaysAfterPlayedOverride = nil
            } else {
                guard case .integer(let days) = value, let whole = Int(exactly: days) else { return false }
                feed.deleteDownloadsDaysAfterPlayedOverride = SettingsPolicy.feedDeleteDownloadsDaysAfterPlayed.validated(whole)
            }
        case .listening:
            if value == .null {
                feed.listeningOptions = nil
            } else {
                guard let options = listeningOptions(from: value) else { return false }
                feed.listeningOptions = options.isStandard ? nil : options
            }
        case .speechPlayback: return SyncPlaybackValues.set(.speech, to: value, in: &feed.playbackScope)
        case .audioPlayback: return SyncPlaybackValues.set(.audio, to: value, in: &feed.playbackScope)
        case .presence, .subscribed, .folder:
            return false
        }
        return true
    }

    /// The choices of `value`, a feed's listening options, that this TextMouth knows. What a later one keeps beside them
    /// is no choice a listener can make here, and is left out. Nil when one of those known here can't be read.
    private static func listeningOptions(from value: JSONValue) -> ListeningOptions? {
        guard case .object = value, let read = SyncValueCoding.decode(ListeningOptions.self, from: value),
              read.unreadable.fields.isEmpty else { return nil }
        return ListeningOptions(
            continuation: read.continuation, skipsFinished: read.skipsFinished,
            predownloadsNext: read.predownloadsNext, nextBookWindow: read.nextBookWindow
        )
    }

    /// The date `value` holds, `.some(nil)` for `.null`, or nil for a value that is neither.
    private static func optionalDate(_ value: JSONValue) -> Date?? {
        if value == .null { return .some(nil) }
        return SyncValueCoding.date(from: value).map { .some($0) }
    }

    /// `value` of `field` as the projection and the applier compare it: a
    /// setting read through its own type and written again, so a value
    /// differing only in a field a later TextMouth added is the same value
    /// here (V04), and this device neither applies it nor records a copy
    /// without that field. A value its type can't read is compared as it is.
    static func comparable(_ value: JSONValue, of field: SyncFeedField) -> JSONValue {
        switch field {
        case .itemPolicy:
            guard value != .null, let read = SyncValueCoding.decode(SyncFeedItemPolicyValue.self, from: value) else { return value }
            return SyncValueCoding.json(read)
        case .listening:
            guard let options = listeningOptions(from: value) else { return value }
            return options.isStandard ? .null : SyncValueCoding.json(options)
        case .speechPlayback: return SyncPlaybackValues.comparable(value, for: .speech)
        case .audioPlayback: return SyncPlaybackValues.comparable(value, for: .audio)
        default:
            return value
        }
    }

    /// The removal marks of the other devices' copies of each feed `changes` removes (FR56):
    /// a feed of the same address (`FeedAddress.comparisonKey`) subscribed apart on another
    /// device, which this device left out as one it subscribes already (`SyncApplier.addNewFeeds`).
    /// Without them, Delete Feed… here would end with that copy added here at the next sync, no
    /// copy of this device's being in its way, and its newest episodes downloaded again; with
    /// them, the feed is deleted on every device, as Delete Feed… is meant to be.
    /// - Parameters:
    ///   - changes: what this record reports; a feed's removal is its `presence` key's `.null`.
    ///   - baseline: the values last recorded or applied here, which hold each removed feed's address.
    ///   - winners: the registers' winning entries.
    ///   - feeds: this device's feeds now: a copy among them, or one of an address another of
    ///     them still has, is no copy left out.
    static func removalsOfCopies(
        removedBy changes: [SyncKey: JSONValue], baseline: SyncProjection, winners: [SyncKey: SyncEntry], feeds: [Feed]
    ) -> [SyncKey: JSONValue] {
        // The addresses of the feeds this record removes.
        var removedAddresses = Set<String>()
        for (key, value) in changes where value == .null {
            guard case .feed(let id, .presence) = key,
                  let text = baseline.values[.feed(id, .address)]?.stringValue, let url = URL(string: text) else { continue }
            removedAddresses.insert(FeedAddress.comparisonKey(url))
        }
        // An address this device still subscribes keeps its copies elsewhere.
        removedAddresses.subtract(feeds.map { FeedAddress.comparisonKey($0.feedURL) })
        guard !removedAddresses.isEmpty else { return [:] }
        let own = Set(feeds.map(\.id))
        var removals: [SyncKey: JSONValue] = [:]
        for (key, entry) in winners {
            guard case .feed(let id, .address) = key, !own.contains(id),
                  // Only a copy left out here: one this device applied is its own, and its removal is reported already.
                  baseline.values[.feed(id, .presence)] == nil, changes[.feed(id, .presence)] == nil,
                  let presence = winners[.feed(id, .presence)], presence.value != .null,
                  let text = entry.value.stringValue, let url = URL(string: text),
                  removedAddresses.contains(FeedAddress.comparisonKey(url)) else { continue }
            removals[.feed(id, .presence)] = .null
        }
        return removals
    }

    /// The record of a feed this device lacks, made from its winning values:
    /// its address, when it began, and its folder (`folderID`, as the folder
    /// plan lands it), with its settings written on. Nil when the address or
    /// the date is missing or unreadable, so the feed waits for them.
    static func makeFeed(id: UUID, values: [SyncFeedField: JSONValue], folderID: UUID) -> Feed? {
        guard let text = values[.address]?.stringValue, let url = URL(string: text), FeedTransport.isWebAddress(url),
              let subscribed = values[.subscribed].flatMap(SyncValueCoding.date(from:)) else { return nil }
        var feed = Feed(id: id, feedURL: url, folderID: folderID, subscribedDate: subscribed)
        // `newestItemDate` is the subscription's date here; the host moves it to when the feed
        // arrived (`FeedCenter.applySync`), so the episodes already out are not new on this device.
        for field in feedFields where field != .address {
            if let value = values[field] { set(field, to: value, in: &feed) }
        }
        return feed
    }
}
