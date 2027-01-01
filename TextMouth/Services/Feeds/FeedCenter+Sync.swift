import Foundation
import TextMouthBase

// FeedCenter+Sync.swift: the feed engine's half of syncing feeds between
// devices (FR56, phase 1). The pure merge (`SyncMerge.apply`) says what the
// winners do to this device's feeds; this carries it out through the store
// and the engine's own commands, so a synced change has the side effects the
// listener's would (the newest-N rule's pass after a choice changes, checking
// stopping at Unsubscribe).

extension FeedCenter {
    /// The subscriptions as the sync projects them, or nil until the records
    /// have loaded: before then the store holds none, which must never read
    /// as every feed removed (`SyncLibraryHost.syncFeeds`).
    var syncFeeds: [Feed]? {
        store.feedsForSync
    }

    /// Carries out what a merge does to the feeds: adds a record for each feed
    /// another device subscribed to, checking it at once when it is subscribed
    /// and the engine works on its own; writes each changed feed's synced
    /// fields through the engine's commands; and deletes each feed another
    /// device deleted, as Delete Feed… does, with this device's removal
    /// setting.
    /// A feed a person changed since the merge was made (`SyncFeedApplication.startFeeds`)
    /// keeps their change, as a book's row does (`SyncRowMerge`): none of the merge's fields
    /// goes over theirs, it is not deleted, and what waits is offered again, by when the
    /// person's change is recorded and outranks the merge's.
    /// - Returns: The feeds whose change did not land (the records not loaded,
    ///   a feed gone meanwhile, one subscribed here meanwhile, a deletion
    ///   refused because a download is in use or the feed was changed), and
    ///   the single settings and marks that didn't: these keys are applied
    ///   again at a later sync.
    func applySync(_ application: SyncFeedApplication) async -> SyncFeedRefusals {
        let named = Set(application.feedsToAdd.map(\.id) + application.feedsToChange.map(\.id) + application.feedsToRemove)
            .union(application.edits.keys)
        guard store.hasLoaded else { return SyncFeedRefusals(feeds: named) }
        var failed = Set<UUID>(), kept = Set<SyncKey>()
        /// Notes `refused` of the feed `id`, or the whole feed for nil.
        func note(_ refused: Set<SyncKey>?, of id: UUID) {
            if let refused { kept.formUnion(refused) } else { failed.insert(id) }
        }
        for feed in application.feedsToAdd where !addSyncedFeed(feed) { failed.insert(feed.id) }
        for feed in application.feedsToChange {
            note(changeSyncedFields(to: feed, from: application.startFeeds[feed.id]), of: feed.id)
        }
        for (id, edits) in application.edits { note(applyEpisodeMarks(edits, to: id), of: id) }
        for feedID in application.feedsToRemove {
            if store.isRemoving(feedID) {
                failed.insert(feedID)
                continue
            }
            // A feed a person changed since the merge was made waits: their change may bring it back.
            if let start = application.startFeeds[feedID], let current = store.record(of: feedID)?.feed,
               SyncFeedValues.values(of: [current]) != SyncFeedValues.values(of: [start]) {
                failed.insert(feedID)
                continue
            }
            do {
                // Nil: no record (gone already, which is the merge's aim) or a deletion under way.
                // Its library folder follows the folder's own keys, as the deleting device left it.
                if try await deleteFeed(feedID, fromSync: true) == nil, store.record(of: feedID) != nil { failed.insert(feedID) }
            } catch {
                failed.insert(feedID)
                DiagnosticLog.event(.feeds, "FEED_SYNC: a feed another device deleted stays for now (\(type(of: error)))") // l10n: no (debug log text, which stays English)
            }
        }
        return SyncFeedRefusals(feeds: failed, keys: kept)
    }

    /// Write Mark All Played in one record. Preserve a concurrent decision and
    /// leave any busy or failed deletion for the ordinary next-sync retry.
    /// - Returns: The marks that didn't land; nil when the whole feed waits.
    private func applyEpisodeMarks(_ edits: [SyncEpisodeEdit], to feedID: UUID) -> Set<SyncKey>? {
        guard !store.isRemoving(feedID), store.record(of: feedID) != nil else { return nil }
        var pending: [FeedItem.ID: SyncEpisodeEdit] = [:]
        var refused = Set<SyncKey>()
        /// The mark `field` of the item `id` waits for a later sync.
        func refuse(_ field: SyncFeedItemField, of id: FeedItem.ID) {
            refused.insert(.feedItem(SyncEpisode(feedID: feedID, itemID: id), field))
        }
        for edit in edits {
            switch edit.mark {
            case .deleted(let date):
                do { try deleteItem(edit.itemID, of: feedID, syncedAt: date) }
                catch { refuse(.deleted, of: edit.itemID) }
            case .setPlayedDate: pending[edit.itemID] = edit
            }
        }
        guard !pending.isEmpty else { return refused }
        var heard: [UUID] = [], unheard: [UUID] = []
        store.update(feedID) { record in
            for index in record.items.indices {
                let item = record.items[index]
                guard let edit = pending.removeValue(forKey: item.id), case .setPlayedDate(let date) = edit.mark else { continue }
                guard item.deletedDate == nil, item.playedDate == edit.wasPlayed else { refuse(.played, of: item.id); continue }
                record.items[index].playedDate = date
                // It played on another device alone: a download here that was still to be heard still is.
                if date != nil, item.hasUnheardDownload { record.items[index].dateUnheardDownload(at: environment.now()) }
                if let id = item.state.linkedBookID {
                    if date == nil { unheard.append(id) } else { heard.append(id) }
                }
            }
        }
        if !heard.isEmpty { library?.feedBooksMarkedPlayed(heard) }
        if !unheard.isEmpty { library?.feedBooksMarkedUnplayed(unheard) }
        requestSweep()
        requestItemPolicyPass(for: [feedID])
        for id in pending.keys { refuse(.played, of: id) }
        return refused
    }

    /// Adds the record of `feed`, which another device subscribed to, unless
    /// this device has one of that ID already. Its newest date is moved to
    /// now, so the episodes out before it arrived are not new here. A
    /// subscribed feed is checked at once, as discretionary work (it waits
    /// for a network without data limits), so its folder lists its episodes.
    /// - Returns: False, adding nothing, when a feed of its address was
    ///   subscribed here since the merge was made: the next merge leaves the
    ///   copy out, as it leaves out any copy of a feed this device has.
    private func addSyncedFeed(_ feed: Feed) -> Bool {
        guard !store.isRemoving(feed.id) else { return false }
        guard store.record(of: feed.id) == nil else { return true }
        guard subscribedFeed(at: feed.feedURL) == nil else { return false }
        var arriving = feed
        arriving.newestItemDate = max(feed.subscribedDate, environment.now())
        store.add(FeedRecord(feed: arriving))
        DiagnosticLog.event(.feeds, "FEED_SYNC: added \(feed.id.logTag) from another device") // l10n: no (debug log text, which stays English)
        refreshSoon(arriving)
        return true
    }

    /// Writes the synced fields of `feed` to this device's record of it,
    /// through the commands the listener's changes take, and only where they
    /// differ and this device's value is still `start`'s (the record the
    /// merge was made from; nil writes every field that differs).
    /// - Returns: The keys of the fields a person changed since `start`,
    ///   which keep their value; nil for a feed this device no longer has.
    private func changeSyncedFields(to feed: Feed, from start: Feed?) -> Set<SyncKey>? {
        guard let current = store.record(of: feed.id)?.feed else { return nil }
        var kept = Set<SyncKey>()
        /// Whether the merge's `value`, which travels as `fields`, lands: it differs from this device's, and this
        /// device's is still the one the merge was made from.
        func lands<Value: Equatable>(_ value: KeyPath<Feed, Value>, as fields: SyncFeedField...) -> Bool {
            guard current[keyPath: value] != feed[keyPath: value] else { return false }
            if let start, current[keyPath: value] != start[keyPath: value] {
                kept.formUnion(fields.map { .feed(feed.id, $0) })
                return false
            }
            return true
        }
        if lands(\.feedURL, as: .address) {
            store.update(feed.id) { $0.feed.feedURL = feed.feedURL }
            refresher.addressChanged(of: feed.id)
        }
        // A refresh may have landed between projection and application.
        // Union with the live record, and never cross a competing redirect.
        if let items = feed.seenItemDigests, store.record(of: feed.id)?.feed.feedURL == feed.feedURL {
            store.update(feed.id) { $0.feed.rememberItems(items) }
        }
        if lands(\.folderID, as: .folder) { setFolder(feed.folderID, of: feed.id) }
        if lands(\.itemPolicyOverride, as: .itemPolicy) {
            // Not through `setItemPolicy`: its quiet time is for a number being typed, and its
            // announcement for the listener who made the change, on the other device. The rule's pass follows.
            store.update(feed.id) { $0.feed.itemPolicyOverride = feed.itemPolicyOverride }
            requestItemPolicyPass(for: [feed.id])
        }
        if lands(\.deleteDownloadsDaysAfterPlayedOverride, as: .deleteAfterPlayed) {
            setDeleteDownloadsDaysAfterPlayed(feed.deleteDownloadsDaysAfterPlayedOverride, of: feed.id)
        }
        if lands(\.listeningOptions, as: .listening) { setListeningOptions(feed.listeningOptions, of: feed.id) }
        if lands(\.playbackScope, as: .speechPlayback, .audioPlayback) { setPlaybackScope(feed.playbackScope, of: feed.id) }
        if lands(\.unsubscribedDate, as: .unsubscribed) { applySyncedSubscription(of: feed, current: current) }
        return kept
    }

    /// Unsubscribes or subscribes again as another device did. Unsubscribing
    /// goes through `unsubscribe(_:)`, deleting none of the packages kept for
    /// removed downloads (nobody here was asked), and then takes the other
    /// device's date, so every device holds one value. Subscribing again
    /// clears the date at once, before the merge's baseline is taken, and
    /// checks the feed as discretionary work.
    private func applySyncedSubscription(of feed: Feed, current: Feed) {
        if let date = feed.unsubscribedDate {
            if current.isSubscribed { unsubscribe(feed.id) }
            store.update(feed.id) { $0.feed.unsubscribedDate = date }
        } else {
            store.update(feed.id) { $0.feed.unsubscribedDate = nil }
            DiagnosticLog.event(.feeds, "FEED_SYNC: \(current.id.logTag): subscribed again on another device") // l10n: no (debug log text, which stays English)
            refreshSoon(feed)
        }
    }

    /// Check new and renewed subscriptions under the same network rules as a scheduled check.
    private func refreshSoon(_ feed: Feed) {
        guard feed.isSubscribed, environment.worksOnItsOwn else { return }
        let feedID = feed.id
        Task { [weak self] in _ = await self?.refresher.refresh(feedID, origin: .scheduled) }
    }
}
