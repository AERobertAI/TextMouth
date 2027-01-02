import Foundation
import TextMouthBase

// MARK: - The Engine (FR43, sections 4 to 6)

/// What one exchange with the folder found.
struct SyncExchangeResult: Equatable, Sendable {
    /// The keys whose winning entry changed by what other devices wrote.
    var changedKeys: Set<SyncKey> = []
    /// What was read from other devices (cursors, times, devices not arrived).
    var read = SyncReadResult()
    /// Changes still waiting for iCloud Drive to upload.
    var pendingChanges = 0
    /// Why an upload failed, as the drive said (a full drive).
    var uploadProblem: SyncProblem?
    /// How many outbox files were copied into the folder.
    var filesCopied = 0
    /// Whether this device found its own folder holding another incarnation's files (a restored or copied
    /// library) and so took a new identity.
    var tookNewIdentity = false
}

/// The steps of a run, in the order the code reaches them, after each of which a test stops the engine to see what a
/// crash there leaves (section 11): the outbox write (inside a record), the end of the record, the copy into the
/// folder, the upload check, the read of other devices' files, the merge, the saves of the registers, the clock,
/// and the cursors, and then the apply.
enum SyncStep: String, CaseIterable, Sendable {
    case outboxWrite, record, copy, upload, read, merge, registers, clock, cursors, apply
}

/// What recording the library did.
struct SyncRecordResult: Equatable, Sendable {
    /// How many keys were recorded.
    var recorded = 0
    /// How many book removals were held back, not sent: a library emptied at once (index recovery, a
    /// wrong folder) is not a person's removal of every book.
    var heldRemovals = 0
    /// How many feed removals were held back, not sent, the same way (FR56).
    var heldFeedRemovals = 0
    /// Exactly the rows counted above, so Sync Now cannot confirm a later batch.
    var heldKeys: Set<SyncKey> = []
    /// Whether a book removed here is back from Recently Deleted (FR103): the store may hold newer values for its
    /// row, which only an apply puts there.
    var returnsBooks = false
    /// What was done to an episode must reach what waits for a download, even if no other device writes: a Delete
    /// Episode… before the catalogue expires its record, and the place and bookmarks of a row that is gone or made anew.
    var changesWaitingEpisodes = false
    /// What of the library this version can't read, so that it was not recorded (B134).
    var unreadable = SyncUnreadableParts()
    /// The books whose new file here is of the other kind, text or audio, than the one the other devices have. Their
    /// places wait until it has gone up (B250).
    var booksWithoutPlaces: Set<UUID> = []
}

/// What names this device in the store.
struct SyncDeviceIdentity: Equatable, Sendable {
    /// The name other devices show ("Mac", "iPhone").
    var name: String
    /// "macos" or "ios".
    var platform: String
    /// The app's version.
    var appVersion: String
    /// This install's ID (`SyncPreferences.installID`).
    var installID: String
}

/// A value to stamp and record.
private struct PendingChange {
    var key: SyncKey
    var value: JSONValue
    var byHand: Bool
    /// No complete baseline dates this value (including late-loading feeds), or the book's file gave it.
    var recovering = false
    /// For the baseline alone, and sent to nobody: from a package older than this device's recorded checkpoint, or
    /// an option every new library starts with.
    var staysHere = false
    /// For a mark the merge itself makes, and for a value read anew from the book's file, the stamp of what it answers: it
    /// comes right after that.
    var answers: SyncStamp?
    /// Time of an earlier action, such as a backup scan or removal request.
    var reserved: SyncStamp?
}

/// The sync engine for one store on one device: the device's own files, the
/// outbox, the registers, and the exchange with the folder. An actor, so the
/// library never waits on it (R2); the center, on the main actor, calls it
/// and applies what it returns.
///
/// It holds no library: callers pass projections and libraries in, and take
/// applications and counts out, so every step is a pure merge or a file write.
actor SyncEngine {
    /// The device's own files.
    private let local: SyncLocalFiles
    /// This device in the store.
    private let identity: SyncDeviceIdentity
    /// Reads the time, so a test sets it.
    private let now: @Sendable () -> Date
    /// Since when this start of TextMouth has told the listener that a removal counts on every device.
    private let started: Date
    private var outbox: SyncOutbox
    private var clock: SyncClock
    private var registers: SyncRegisters
    private var baseline: SyncProjection
    /// The book and folder keys the baseline holds that the library lacked at launch, held until the first apply (R7).
    private var launchHold = SyncLaunchHold()
    /// Whether the last record found a reading list that this TextMouth can't read in full (B119).
    private var listWasUnreadable = false
    /// Whether this device must publish a snapshot at its next exchange: it is new, or restored.
    private var snapshotDue: Bool
    /// How many change files make a snapshot due, so old files can leave the outbox and a joining device reads little.
    private let snapshotEvery = 100
    /// How long a snapshot may go without being renewed, in seconds.
    private let snapshotInterval: TimeInterval = 86_400
    /// The book and feed removals the last record held back.
    private var heldKeys: Set<SyncKey> = []
    /// The subset backed by explicit, local book removal requests.
    private var heldBookIDs: Set<UUID> = []
    /// How many runs in a row found a file of this device in the folder that could not be read.
    private var unreadableRuns = 0
    /// The most book removals one record may send: more, or most of the library at once, is held back.
    static let massRemovalLimit = 20

    /// A stop a test injects after a step, to see what a crash there leaves (tests only; nothing sets it in the app).
    private var stopAfter: (@Sendable (SyncStep) throws -> Void)?

    /// Sets the stop after steps (tests only).
    func setStopAfter(_ stop: (@Sendable (SyncStep) throws -> Void)?) {
        stopAfter = stop
    }

    /// This device's ID.
    var deviceID: String { outbox.device.deviceID }

    /// Opens the device's files, making them when the device is new or its
    /// library was restored onto another install (a new ID, then a
    /// snapshot), and puts back into the registers any outbox file past
    /// `throughSeq` that a crash kept out (section 4, step 6).
    ///
    /// It reads megabytes of JSON for a large library: call it off the main actor (`SyncEngine.open`).
    /// - Parameter started: when the launch began, or sync was turned on; now by default.
    init(local: SyncLocalFiles, identity: SyncDeviceIdentity, now: @escaping @Sendable () -> Date = { Date() }, started: Date? = nil) throws {
        self.local = local
        self.identity = identity
        self.now = now
        self.started = started ?? now()
        try local.prepare()

        let state = local.loadDevice()
        var resumed: SyncOutbox?
        if let state, state.installID == identity.installID {
            var candidate = SyncOutbox(local: local, device: state)
            do {
                try candidate.adoptUnindexedFiles()
                resumed = candidate
            } catch is SyncOutboxConflict {
                // The restored device file and the outbox belong to different writers (B487).
                // Set the outbox aside below, just as on finding another writer in the shared folder.
            }
        }
        let outbox: SyncOutbox
        if let resumed {
            outbox = resumed
        } else {
            // A new library, one restored onto another install, or a conflicting outbox.
            let newDevice = try Self.startNewIdentity(local: local, identity: identity, replacing: state)
            outbox = SyncOutbox(local: local, device: newDevice)
        }
        var registers: SyncRegisters
        if let saved = local.savedRegisters() {
            registers = saved
        } else {
            // The outbox can rebuild our own changes, but a peer may have sent more since our last
            // snapshot. Forget its cursor on disk before even an offline record can save incomplete
            // registers and make those files look merged again on the next launch (B418).
            registers = SyncRegisters()
            registers.cursors = SyncCursors()
            try local.saveCursors(SyncCursors())
        }
        if registers.cursors == nil {
            // TextMouth 0.6.21 or earlier saved these registers: just now, or before a backup they were put back from (B485).
            let saved = local.loadCursors()
            registers.cursors = saved.areInRegisters == true ? SyncCursors() : saved
        }
        // Files past `throughSeq` never reached the registers.
        let missed = outbox.entries(after: registers.throughSeq)
        if !missed.isEmpty {
            registers.merge(missed)
            registers.throughSeq = outbox.device.lastSeq
        }
        self.outbox = outbox
        self.registers = registers
        clock = local.loadClock(device: outbox.device.deviceID)
        // Its file can be gone, or older than the registers. What is chosen now comes after all they hold.
        if let newest = registers.entries.values.map(\.stamp).max() { clock.observe(newest, at: now()) }
        baseline = local.loadBaseline()
        snapshotDue = resumed == nil
        // Whatever an earlier run left half made in Staging is not wanted: nothing is fetching now.
        if let leftovers = try? FileManager.default.contentsOfDirectory(at: local.stagingFolder, includingPropertiesForKeys: nil) {
            for leftover in leftovers { try? FileManager.default.removeItem(at: leftover) }
        }
    }

    /// Opens the engine off the main actor: its files are read there.
    static func open(local: SyncLocalFiles, identity: SyncDeviceIdentity, now: @escaping @Sendable () -> Date, started: Date) async throws -> SyncEngine {
        try await Task.detached(priority: .utility) {
            try SyncEngine(local: local, identity: identity, now: now, started: started)
        }.value
    }

    /// Makes a new identity for this library: a new device ID and incarnation, the old outbox set aside
    /// (never adopted, and never deleted), and empty registers, cursors, baseline, and clock, so the library is
    /// recorded afresh as a joining one. Returns the new state.
    private static func startNewIdentity(local: SyncLocalFiles, identity: SyncDeviceIdentity, replacing old: SyncDeviceState?) throws -> SyncDeviceState {
        // Until all the rest is as new, the state is no install's: after a stop or a failed write in between, the next start
        // comes here again. It would keep the old clock, whose stamps for the old ID no backup or removal may use.
        var state = SyncDeviceState(deviceID: UUID().uuidString.lowercased(), incarnation: UUID(), installID: "", lastSeq: 0)
        try local.saveDevice(state)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: local.outboxFolder.path) {
            // Even when device.json is damaged, so no old file is adopted under the new ID.
            let name = "Outbox." + (old?.deviceID ?? "unknown") + "." + UUID().uuidString.lowercased()
            try fileManager.moveItem(at: local.outboxFolder, to: local.root.appendingPathComponent(name, isDirectory: true))
        }
        try local.prepare()
        try local.write(SyncOutboxIndex(), to: local.outboxIndexURL)
        try local.saveRegisters(SyncRegisters())
        try local.saveCursors(SyncCursors())
        try local.saveBaseline(SyncProjection())
        try local.saveClock(SyncClock(device: state.deviceID))
        state.installID = identity.installID
        try local.saveDevice(state)
        return state
    }

    /// Takes a new identity while running: this library's files were restored or copied from an older state
    /// (the folder holds its device's files past what this device wrote, or of another incarnation).
    private func takeNewIdentity() throws {
        let state = try Self.startNewIdentity(local: local, identity: identity, replacing: outbox.device)
        outbox = SyncOutbox(local: local, device: state)
        clock = SyncClock(device: state.deviceID)
        registers = SyncRegisters()
        baseline = SyncProjection()
        launchHold = SyncLaunchHold()
        heldBookIDs = []
        heldKeys = []
        snapshotDue = true
    }

    // MARK: Recording

    /// Saves the baseline with the number of the library.json there now, by which a launch can tell an older one put back
    /// from a backup (B120). While there is none, as after an index that is not to be used, the baseline keeps its number.
    private func saveBaseline() throws {
        if let number = local.indexNumber { baseline.indexNumber = number }
        try local.saveBaseline(baseline.saved)
    }

    /// Stamps `changes`, writes them as the next outbox file, and puts them in the registers. The
    /// outbox file is written first, then the clock, registers, and (when asked) baseline, so a crash in
    /// between is found at the next start.
    @discardableResult
    private func append(_ pairs: [PendingChange], updatingBaseline: Bool, joining: Bool = false) throws -> Int {
        guard !pairs.isEmpty else { return 0 }
        let deviceID = outbox.device.deviceID
        // A device's first record in a store is a joining, restored, or copied library: its old places and
        // undated values are stamped as old as they are, so they lose to what the store holds already.
        // So is this device's first record of its books' shared values (FU25): what each book held before
        // they traveled is no fresh choice. One that the baseline has was recorded before, whatever an
        // older device file that came back says.
        let joinsSharedValues = outbox.device.hasRecordedSharedValues != true
        let subscriptions = Set(pairs.compactMap(\.key.subscription))
        let aliases = subscriptions.isEmpty ? nil : SyncFeedAliases(registers)
        let previousEntries = aliases?.sharing(registers, with: subscriptions).entries ?? registers.entries
        var localOnly: [SyncEntry] = []
        var companions: [SyncEntry] = []
        var outgoing = pairs.compactMap { pair -> SyncEntry? in
            let time = now()
            let stamp: SyncStamp
            if let reserved = pair.reserved {
                stamp = reserved
                clock.observe(reserved, at: time)
            } else if let answered = pair.answers {
                stamp = answered.next(by: deviceID)
            } else if joining || pair.recovering || pair.staysHere
                        || (joinsSharedValues && pair.key.isSharedValue && baseline.values[pair.key] == nil) {
                stamp = SyncMerge.joiningStamp(for: pair.key, value: pair.value, device: deviceID, now: time)
            } else {
                // Keep on All Devices is in no baseline: a person changes what the store says of it.
                let previous = previousEntries[pair.key]
                stamp = SyncMerge.checkpointStamp(
                    for: pair.key, value: pair.value, previous: previous,
                    held: updatingBaseline ? baseline.values[pair.key] : previous?.value, recorded: clock.next(at: time), now: time
                )
            }
            let entry = SyncEntry(key: pair.key, value: pair.key.wireValue(pair.value), stamp: stamp, byHand: pair.byHand)
            // An undated value can tie the original joining stamp. Device
            // ID, text order or a stale hand-edit flag would then decide.
            // Remember it locally for comparison until the winners land.
            if pair.staysHere || (pair.recovering && stamp.wall == 0 && previousEntries[pair.key] != nil) {
                localOnly.append(entry)
                return nil
            }
            // One stamp for a bookmark and the recording it came from.
            // Clear the latter when the bookmark goes or becomes text.
            if let key = pair.key.audioPlaceKey, pair.value["audioPlace"] != nil || registers.entries[key] != nil {
                companions.append(SyncEntry(key: key, value: pair.value["audioPlace"] ?? .null, stamp: stamp, byHand: false))
            }
            // Keep an older device's rename distinct from a move (FR113).
            if let key = pair.key.passageKey,
               let words = SyncKey.passageChange(for: pair.value, previous: registers.entries[key]?.value) {
                companions.append(SyncEntry(key: key, value: words, stamp: stamp, byHand: false))
            }
            // The same stamp as the backup, so this hint can never bring
            // back a removed book that the backup itself wouldn't.
            if case .book(let id, .content) = pair.key, let original = pair.value["audioImportHash"],
               let file = pair.value["md5Hash"] {
                let hashes = JSONValue.object(["audioImportHash": original, "md5Hash": file])
                companions.append(SyncEntry(key: .audioChecksums(id), value: hashes, stamp: stamp, byHand: false))
            }
            return entry
        }
        outgoing += companions
        // The baseline stays in the local IDs that the next projection will read.
        let sent = aliases?.sending(outgoing, over: registers) ?? outgoing
        let seq = sent.isEmpty ? nil : try outbox.writeFile(sent)
        // The outbox file is on disk: the registers and the baseline take the entries in memory at once, before any
        // save that may fail, so a snapshot made after a failed save still holds them (a snapshot that left them out
        // would make every device skip the files that do).
        registers.merge(sent)
        if let seq { registers.throughSeq = seq }
        if updatingBaseline {
            // Only `absorb` writes the baseline: it forgets removals, notes hand edits, and keeps list orders.
            baseline.absorb(outgoing)
            baseline.absorb(localOnly)
        }
        if seq != nil { try outbox.saveIndex() }
        try stopAfter?(.outboxWrite)
        try local.saveClock(clock)
        try local.saveRegisters(registers)
        if updatingBaseline { try saveBaseline() }
        return sent.count
    }

    /// Compares `library`'s projection with the baseline and records each changed key
    /// (section 6, the recorder). The projection is made here, off the main thread. The first
    /// record after launch learns which books and folders the library lacks (`SyncLaunchHold`),
    /// and none of those is reported removed until `settleLaunch` (R7). A record that would remove
    /// a great many books at once is held back and reported, not sent.
    /// - Parameters:
    ///   - feeds: the subscriptions (FR56), or nil while the host has none to give: no feed
    ///     key is then recorded, and no feed is reported added or removed.
    ///   - rules: the lists of rules (FR117): one that can't be read now is not recorded.
    ///   - readAgain: whether the library was read from the disk again since the last record, as by an
    ///     index recovery: what it lacks is then held as at launch, until the next `settleLaunch`.
    ///   - confirming: the removals held when the listener chose Sync Now. Only this record may send them.
    ///   - unsaved: what of `library` and the feeds can't be saved now: the next start won't find it.
    @discardableResult
    func record(
        library: Library, feeds: [Feed]? = nil, rules: SyncRuleFiles = SyncRuleFiles(), readAgain: Bool = false,
        removalIDs: Set<UUID>? = nil, confirming: Set<SyncKey> = [], feedRecords: [UUID: FeedRecord] = [:],
        unsaved: SyncUnsavedRecords = SyncUnsavedRecords()
    ) throws -> SyncRecordResult {
        // An empty private snapshot would otherwise look like removing every book.
        guard library.belongsToSharedLibrary else { throw CocoaError(.fileWriteNoPermission) }
        if readAgain {
            launchHold = SyncLaunchHold()
            // What was in memory alone went with the library that had it.
            baseline = baseline.saved
        }
        // A book's content is what this device holds of it, never the registers' winner: another device's
        // version is no change of this device's, and stays out of the baseline until its files are here (B37).
        var projection = SyncProjection.of(library, contents: heldContents(), feeds: feeds, rules: rules.lists, feedRecords: feedRecords)
        let otherKind = booksOfOtherKind(in: library)
        projection.leaveOut(placesOf: otherKind.replaced, settingsOf: otherKind.awaited)
        let requests = (removalIDs ?? []).compactMap { local.removal($0, device: outbox.device) }
        let isBehind = baseline.absorbUnsaved(in: projection, removed: Set(requests.map(\.book)), unsaved: unsaved)
        // A backup can write a content key into an otherwise lost
        // baseline. Only a full library record can vouch for removals.
        let joining = !baseline.hasLibraryRecord
        if joining {
            baseline.keepOnlyContent()
            baseline.seedUnreadableList(from: projection)
        }
        // The listener has made a list in place of one that could not be read. What that one held isn't known here, so
        // nothing was taken off it: the next merge puts the store's books on the new list. An index read again is another
        // matter: its list is as it was saved, and is compared as ever.
        if listWasUnreadable, !projection.leavesListAlone, !readAgain { baseline.forgetReadingList() }
        listWasUnreadable = projection.leavesListAlone
        // What the folders' listening options were before they traveled (FU140) is no choice made now.
        let joinsFolderOptions = !baseline.knowsFolderOptions
        // A list of rules recorded for the first time joins the store's with what it holds, and so does one that only
        // stands in for a file that is gone (FR117): what it lacks was not deleted, and the store's rules return to it.
        let recordedRules = Set((outbox.device.recordedRuleLists ?? []).compactMap(SyncRuleList.init(rawValue:)))
        var joiningRules = projection.ruleLists.subtracting(recordedRules)
        if rules.textStandsIn, projection.ruleLists.contains(.text) { joiningRules.insert(.text) }
        for list in joiningRules { baseline.forgetRules(of: list) }
        let openingFeeds = feeds != nil && !launchHold.hasObservedFeeds
        let joiningFeeds = openingFeeds && !baseline.values.keys.contains { $0.feedID != nil }
        let opening = !launchHold.hasObserved
        // The feeds often load after the library (FR56). What a launch asks of a value, its first record alone answers:
        // the feeds' record comes later, and must find nothing of the books to undo.
        let isJustRead: @Sendable (SyncKey) -> Bool = { $0.subscription == nil ? opening : openingFeeds }
        let partsWithEpisodes = launchHold.observeLaunch(baseline: baseline, now: projection)
        var changes = SyncMerge.changes(from: baseline, to: projection, hold: launchHold)
        // The rows the store has and this baseline doesn't: at launch they are copies from before it forgot them.
        let newRows = Set(changes.keys.compactMap(\.rowPresence)).filter(isNewToBaseline)
        let isNewRow = { (key: SyncKey) in key.rowPresence.map(newRows.contains) ?? false }
        let doubted = changes.filter { isJustRead($0.key) }
        if !doubted.isEmpty {
            let made = SyncMerge.changesOfAMerge(
                among: doubted, in: library, feeds: feeds, rules: rules, held: heldContents(), winners: registers,
                isByHand: { [baseline] in projection.byHand.contains($0) && !baseline.byHand.contains($0) }, isNewRow: isNewRow
            ).filter { isJustRead($0.key) }
            var known = baseline
            known.absorb(made, ofAMerge: true)
            if known != baseline {
                baseline = known
                changes = SyncMerge.changes(from: baseline, to: projection, hold: launchHold)
                try saveBaseline()
            }
        }
        // What waited for an episode is put in place as a refresh lists it, or as its download lands, and that can come
        // before a merge has told the baseline. The store says the same already: sent again it would be dated now, and undo
        // what another device has changed since.
        let ofEpisodes = changes.keys.filter { $0.episode != nil }
        let winnersOfEpisodes = ofEpisodes.isEmpty ? [:] : sharedWinners(for: ofEpisodes).entries
        let alreadyTold = Set(ofEpisodes.filter { key in
            guard let value = changes[key], let winner = winnersOfEpisodes[key] else { return false }
            return SyncValueCoding.isSame(winner.value, value, for: key)
        })

        // A privacy change must also travel on the first record after
        // relaunch. An ordinary merge ignores an anchor-only difference.
        projection.retirePrivateValues(from: baseline, in: &changes)
        // A file's further authors that stand beside a typed one here are of that credit. The store can still have them as
        // the file's, as where the baseline was lost, and the other devices keep those away from a typed author (B396).
        let credited = projection.byHand.filter { key in
            guard case .bookValue(let id, BookSharedValues.coauthors.name) = key, changes[key] == nil else { return false }
            return registers.entries[key]?.byHand == false && registers.entries[.book(id, .author)]?.byHand == true
        }
        for key in credited { changes[key] = projection.values[key] }

        // A device with receipts sends only explicit book removals. The
        // engine's standalone histories model edits directly, without a host.
        // Keep the launch hold intact for everything else, even another book
        // missing from the very same index. A failed or undone action leaves
        // a live row, and an unreadable row cannot vouch for a deletion.
        var requested: [SyncKey: SyncStamp] = [:]
        if removalIDs != nil {
            changes = changes.keepingEntries { key, value in
                if case .book(_, .presence) = key { return value != .null }
                return true
            }
            let unreadable = library.unreadableBookIDs
            for request in requests {
                let key = SyncKey.book(request.book, .presence)
                guard !joining, baseline.values[key] == .bool(true), projection.values[key] == nil,
                      !unreadable.contains(request.book) else { continue }
                requested[key] = max(requested[key] ?? request.stamp, request.stamp)
                changes[key] = .null
            }
            requested = followingWhatWasHere(requested, atLaunch: opening)
        }

        // A mass removal is not a person's: index recovery or a wrong folder empties the library, or the
        // feeds (FR56), at once. Books and feeds are each measured against their own number.
        // A batch held at an earlier record waits for its own answer, and isn't counted again: it would take every
        // removal made after it for a part of it.
        let confirmedKeys = heldKeys.intersection(confirming)
        let waiting = Set(requests.filter(\.held).map { SyncKey.book($0.book, .presence) }.filter { requested[$0] != nil })
        var heldBooks = massRemoval(in: changes.keepingEntries { !waiting.contains($0.key) }) {
            if case .book(_, .presence) = $0 { return true } else { return false }
        }
        // Only requests the listener made can protect a local absence
        // from re-addition. Never hide a book missing through index loss.
        heldBooks.formUnion(waiting)
        heldBooks.subtract(confirmedKeys)
        for request in requests where heldBooks.contains(.book(request.book, .presence)) { try local.hold(request) }
        heldBookIDs = Set(heldBooks.intersection(requested.keys).compactMap(\.bookID))
        let heldFeeds = massRemoval(in: changes) { if case .feed(_, .presence) = $0 { return true } else { return false } }
            .subtracting(confirmedKeys)
        heldKeys = heldBooks.union(heldFeeds)
        for key in heldKeys { changes[key] = nil }
        if !heldKeys.isEmpty {
            DiagnosticLog.event(.storage, "SYNC_RUN: \(heldBooks.count) book and \(heldFeeds.count) feed removals were held back, not sent, as they are most of the library or too many at once") // l10n: no (debug log text)
        }
        // A feed deleted here takes the copies of it that other devices subscribed apart (FR56), once its own
        // removal is sent: a copy is never counted toward a mass removal, nor sent while its feed's is held.
        if let feeds {
            let copies = SyncFeedValues.removalsOfCopies(removedBy: changes, baseline: baseline, winners: registers.entries, feeds: feeds)
            changes.merge(copies, uniquingKeysWith: { reported, _ in reported })
        }

        // A rebuilt row can lack the saved place and its bookmarks.
        // Keep these differences local until the register values land.
        let justRead = changes.filter { isJustRead($0.key) }
        var staying = justRead.isEmpty ? []
            : baseline.olderReadingKeys(in: justRead, now: projection, winners: sharedWinners(for: justRead.keys))
        // An episode found deleted when the feeds are first looked at was deleted while nothing was recorded, most often
        // with a TextMouth whose Delete Episode… was for its own device alone (FR56). Another device may keep that episode
        // on purpose, so its download goes only for a choice made while the deletion counts on every device (R7): one
        // made since this start, whose question said so. A value holds its date to the second.
        if openingFeeds {
            staying.formUnion(changes.filter { key, value in
                key.isEpisodeDeletion && SyncValueCoding.date(from: value) ?? .distantPast < started.addingTimeInterval(-1)
            }.keys)
        }
        staying.formUnion(alreadyTold)
        let olderWaiting = baseline.olderWaitingKeys(in: changes, rowsOf: launchHold.newEpisodeRows, winners: winnersOfEpisodes)
        staying.formUnion(olderWaiting)
        // Deleting a folder already moves its children on every device. Remember
        // the landing here so a later record cannot send it as a fresh edit (B133).
        staying.formUnion(automaticLandings(in: changes, now: projection))
        // A fold may have reached the library just before a stop, leaving the old ID in the baseline. As in didApply,
        // an option carried over to a folder the store already knew is local until the listener changes it (FU140).
        if opening, !joining, !newRows.isEmpty {
            staying.formUnion(changes.keys.filter { $0.isFolderOption && isNewRow($0) })
        }
        if joining {
            // The options every new library starts with are no choice of a person's. Sent, they would tie with the ones
            // chosen on the first device before it synced, and the device ID would decide.
            let untouched = SyncProjection.of(Library(), contents: [:]).values
            staying.formUnion(changes.keys.filter { untouched[$0] == changes[$0] })
        }
        // A book recovered from Recently Deleted (FR103). Its removal took its keys from the baseline, so nothing tells
        // what another device has changed since: the row's values are recorded as old as they are, and lose to such a
        // change. Where the removal stands, the book's presence alone is the person's word now.
        let returned = Set(changes.compactMap { key, value -> SyncKey? in
            guard case .book(_, .presence) = key, value != .null, baseline.values[key] == nil, registers.entries[key] != nil else { return nil }
            return key
        })
        let isOfReturned = { (key: SyncKey) in
            guard let presence = key.rowPresence, returned.contains(presence) else { return false }
            return key != presence || newRows.contains(presence)
        }
        // What this device read in a book's file by itself, as the first launch of 0.6.13 reads the series and narrator of
        // every book and the title page of each in braille, is no word of a person's: it must not bring back a book that
        // another device removed meanwhile. It comes right after the value it replaces, or, where the store has none that
        // this device held, is as old as can be.
        let isReadFromFile = { (key: SyncKey) in key.isReadFromFile && !projection.byHand.contains(key) }
        let replaced = { [baseline, registers] (key: SyncKey) -> SyncStamp? in
            if credited.contains(key) { return registers.entries[key]?.stamp }
            guard isReadFromFile(key), let held = baseline.values[key], let entry = registers.entries[key],
                  SyncValueCoding.isSame(held, entry.value, for: key) else { return nil }
            return entry.stamp
        }
        let ordered = changes.sorted(byKey: \.key)
        // A removal is dated when the person asked for it. One that was held is asked for now, with Sync Now: what
        // another device did to the book while it waited is no later word than that. So is one without a receipt.
        let askedNow = Set(ordered.map(\.key).filter { $0 == $0.rowPresence && changes[$0] == .null })
            .subtracting(requested.keys.filter { !confirmedKeys.contains($0) })
        requested.merge(followingItsRow(askedNow), uniquingKeysWith: { _, now in now })
        baseline.keepOnDisk(changes.keys, of: unsaved)
        let recorded = try append(ordered.map { [baseline] key, value in
            let answers = replaced(key)
            // A first record after an upgrade discovers marks older than the sync itself.
            let oldEpisode = openingFeeds && key.episode != nil && baseline.values[key] == nil
            return PendingChange(
                key: key, value: value, byHand: projection.byHand.contains(key),
                recovering: joining || oldEpisode || (joiningFeeds && key.feedID != nil) || (opening && isNewRow(key)) || isOfReturned(key)
                    || (answers == nil && isReadFromFile(key)) || key.ruleList.map(joiningRules.contains) ?? false
                    || (joinsFolderOptions && key.isFolderOption),
                staysHere: staying.contains(key), answers: answers, reserved: requested[key]
            )
        }, updatingBaseline: true)
        // From now on, a folder's option that changes is a choice made since.
        let firstOptions = !baseline.hasFolderOptions
        baseline.hasFolderOptions = true
        if firstOptions || isBehind && recorded == 0 { try saveBaseline() }
        if outbox.device.hasRecordedLibrary != true {
            try outbox.updateDevice { $0.hasRecordedLibrary = true }
        }
        // Every book's shared values were looked at: from now on one that changes is a person's choice.
        if outbox.device.hasRecordedSharedValues != true {
            try outbox.updateDevice { $0.hasRecordedSharedValues = true }
        }
        if !projection.ruleLists.isSubset(of: recordedRules) {
            // The names of a later TextMouth's lists stay among them.
            let names = Set(outbox.device.recordedRuleLists ?? []).union(projection.ruleLists.map(\.rawValue))
            try outbox.updateDevice { $0.recordedRuleLists = names.sorted() }
        }
        // Leave a held request on disk. An interrupted append also keeps
        // its receipt until the outbox and baseline have landed together.
        for request in requests where !heldBooks.contains(.book(request.book, .presence)) {
            local.finishRemoval(request.id)
        }
        try stopAfter?(.record)
        return SyncRecordResult(
            recorded: recorded, heldRemovals: heldBooks.count, heldFeedRemovals: heldFeeds.count, heldKeys: heldKeys,
            returnsBooks: !returned.isEmpty,
            changesWaitingEpisodes: partsWithEpisodes || !olderWaiting.isEmpty || changes.keys.contains { $0.isEpisodeDeletion && !staying.contains($0) },
            unreadable: SyncUnreadableParts(of: library, feeds: feeds), booksWithoutPlaces: otherKind.replaced
        )
    }

    /// The books of `library` whose winning version is of the other kind, text or audio, than their files here: what a
    /// listener has saved in these says nothing of those other files (`SyncProjection.leaveOut(placesOf:settingsOf:)`, B250).
    /// `replaced` are those whose own new files haven't gone up, as this device recorded the other kind last, too, and
    /// `awaited` those whose new files, another device's, have yet to come.
    ///
    /// With a winner of the same kind nothing waits, even if the files here haven't gone up: held back unrecorded, a place
    /// saved in them would give way to the store's older one at the next merge.
    private func booksOfOtherKind(in library: Library) -> (replaced: Set<UUID>, awaited: Set<UUID>) {
        var replaced = Set<UUID>(), awaited = Set<UUID>()
        for book in library.books where !book.isFeedItem {
            let key = SyncKey.book(book.id, .content)
            let isOther = { (content: JSONValue) in SyncValueCoding.isAudio(content: content).map { $0 != book.format.isAudio } ?? false }
            guard let winner = registers.entries[key]?.value, isOther(winner) else { continue }
            if isOther(baseline.values[key] ?? winner) { replaced.insert(book.id) } else { awaited.insert(book.id) }
        }
        return (replaced, awaited)
    }

    /// Match SyncFolderPlan's nearest surviving ancestor against the old hierarchy,
    /// before the baseline forgets deleted folders. A different destination is an
    /// explicit move. Stop on incomplete or cyclic paths, even in a damaged baseline.
    /// Check the projected folders directly. A quit before recording the
    /// deletion leaves the missing folder protected by the launch hold.
    private func automaticLandings(in changes: [SyncKey: JSONValue], now: SyncProjection) -> Set<SyncKey> {
        var landings = Set<SyncKey>()
        for (key, destination) in changes {
            switch key {
            case .book(_, .folder), .folder(_, .parent): break
            default: continue
            }
            guard var parent = baseline.values[key] else { continue }
            var seen = Set<UUID>()
            while let id = SyncValueCoding.uuid(from: parent),
                  baseline.values[.folder(id, .presence)] == .bool(true),
                  now.values[.folder(id, .presence)] == nil,
                  seen.insert(id).inserted, let next = baseline.values[.folder(id, .parent)] {
                parent = next
            }
            if !seen.isEmpty, parent == destination { landings.insert(key) }
        }
        return landings
    }

    /// The stamps of the removals `requested`, each put after all that this device had of its book. A record that was
    /// under way as the person removed a book stamps its edits later than the receipt, and such an edit would bring the
    /// book back on every device. So would a value from a device whose clock is far ahead, which this one's doesn't
    /// follow: the baseline tells what the person had before them. Another device's later change still brings the book
    /// back, unless its time is more than a day past the request, which is such a clock too.
    ///
    /// A receipt found at launch may be one that a stop left behind, older than the recovery of its book. It keeps its
    /// time then, so it never outranks the later word that the book is here. A clock far ahead gave no such word.
    private func followingWhatWasHere(_ requested: [SyncKey: SyncStamp], atLaunch: Bool) -> [SyncKey: SyncStamp] {
        guard !requested.isEmpty else { return requested }
        let isOwn = { [deviceID = outbox.device.deviceID] (stamp: SyncStamp) in stamp.device == deviceID }
        let isFarAhead = { (stamp: SyncStamp, asked: SyncStamp) in stamp.wall > asked.wall + SyncClock.maximumAhead }
        var stamps = requested
        for (key, entry) in registers.entries {
            guard let presence = key.rowPresence, let stamp = stamps[presence], let asked = requested[presence],
                  case let after = entry.stamp.nextRemoval(following: key, by: outbox.device.deviceID), after > stamp,
                  isOwn(entry.stamp) || isFarAhead(entry.stamp, asked)
                    || baseline.values[key].map({ SyncValueCoding.isSame($0, entry.value, for: key) }) ?? false else { continue }
            if atLaunch, let here = registers.entries[presence], here.value != .null, here.stamp > asked,
               isOwn(here.stamp) || !isFarAhead(here.stamp, asked) { continue }
            stamps[presence] = after
        }
        return stamps
    }

    /// The stamps of the removals of `rows`, by their presence, that a person asks for now: each comes after every word
    /// the store has on its row, also one from a clock far ahead, which would bring the row back.
    private func followingItsRow(_ rows: Set<SyncKey>) -> [SyncKey: SyncStamp] {
        guard !rows.isEmpty else { return [:] }
        let time = now()
        var stamps: [SyncKey: SyncStamp] = [:]
        for row in rows.sorted(byKey: { $0 }) { stamps[row] = clock.next(at: time) }
        for (key, entry) in registers.entries {
            guard let row = key.rowPresence, let stamp = stamps[row] else { continue }
            stamps[row] = max(stamp, entry.stamp.nextRemoval(following: key, by: outbox.device.deviceID))
        }
        return stamps
    }

    /// Whether the row that `presence` is about lives in the store, though perhaps only because a change made later
    /// than its removal brought it back, while the baseline knows no such row.
    private func isNewToBaseline(_ presence: SyncKey) -> Bool {
        guard baseline.values[presence] == nil, let winner = registers.entries[presence] else { return false }
        return !presence.marksRemoval(winner.value)
            || registers.entries.values.contains { $0.key.rowPresence == presence && $0.bringsBack(from: winner) }
    }

    /// The removals of one kind (`isKind`: the presence keys of books, or of feeds) that `changes`
    /// reports and that look like a mass removal, to be held back: more than `massRemovalLimit` at
    /// once, or more than half of the kind's at least four in the baseline. The caller takes the confirmed ones out.
    private func massRemoval(in changes: [SyncKey: JSONValue], ofKind isKind: (SyncKey) -> Bool) -> Set<SyncKey> {
        let removals = changes.keepingEntries { key, value in isKind(key) && value == .null }.keys
        let known = baseline.values.keys.filter(isKind).count
        guard removals.count > Self.massRemovalLimit || (known >= 4 && removals.count * 2 > known) else { return [] }
        return Set(removals)
    }

    /// Ends the launch hold, once the first apply after launch has had its chance to put books back:
    /// a book or folder still missing is forgotten by the baseline, so it is neither put back nor
    /// reported as removed (R7).
    /// The feeds' hold ends at the first settle given the feeds (FR56).
    func settleLaunch(library: Library, feeds: [Feed]? = nil) throws {
        guard library.belongsToSharedLibrary else { throw CocoaError(.fileWriteNoPermission) }
        launchHold.settle(
            baseline: &baseline, now: SyncProjection.of(library, contents: heldContents(), feeds: feeds),
            preserving: heldBookIDs
        )
        try saveBaseline()
    }

    /// Whether the launch hold of the feeds has yet to end (FR56): until a settle is given them.
    var launchHoldAwaitsFeeds: Bool { launchHold.awaitsFeeds }

    /// Records Keep on All Devices on or off, as a person chose (section 16): never projected from the library.
    func recordKeep(_ keep: Bool, for bookIDs: [UUID]) throws {
        try append(bookIDs.map { PendingChange(key: .book($0, .keep), value: .bool(keep), byHand: true) }, updatingBaseline: false)
    }

    /// Records a book's content, once the backup has it uploaded (section 8). The projection holds a
    /// book's content, so the baseline takes it too, or the next record would stamp it again.
    /// - Parameter joining: true for a first copy of a package that held this store's pointer already: a
    ///   version recorded before, as a library restored from a backup holds it while the other devices' files
    ///   have yet to download. It is stamped as old as it is (`SyncMerge.joiningStamp`), so any version another
    ///   device recorded wins over it, and it stands only where there is none.
    func recordContent(_ content: SyncContent, for bookID: UUID, joining: Bool = false) throws {
        try append(
            [PendingChange(key: .book(bookID, .content), value: SyncValueCoding.json(content), byHand: false)],
            updatingBaseline: true, joining: joining
        )
    }

    /// Whether `manifest` is both the winning content of the book `bookID` and the version this device holds:
    /// no other device's version has arrived since the backup looked (B37).
    func holdsWinningContent(_ manifest: String, of bookID: UUID) -> Bool {
        let key = SyncKey.book(bookID, .content)
        return registers.entries[key]?.value["manifest"]?.stringValue == manifest
            && baseline.values[key]?["manifest"]?.stringValue == manifest
    }

    /// Reserve the time of the scan before any copy can wait on the drive (B136).
    func beginBackup() -> SyncStamp { clock.next(at: now()) }

    /// Identify an already uploaded edit without dating the old backup
    /// anew. Neither a removal nor a competing backup may be undone by a
    /// checksum repair. Recheck the winner after the disk scan (FU126).
    func correctAudioChecksum(of book: Book, in old: SyncContent) throws {
        let key = SyncKey.audioChecksums(book.id)
        guard holdsWinningContent(old.manifest, of: book.id),
              let entry = registers.entries[.book(book.id, .content)], entry.stamp.device == deviceID,
              entry.value["md5Hash"]?.stringValue == old.md5Hash,
              registers.entries[.book(book.id, .presence)]?.value != .null,
              registers.entries[key].map({ $0.stamp >= entry.stamp }) != true else { return }
        let value = JSONValue.object(["manifest": .string(old.manifest), "audioImportHash": .string(old.md5Hash),
                                      "md5Hash": .string(book.md5Hash)])
        try append([PendingChange(key: key, value: value, byHand: false, reserved: entry.stamp)], updatingBaseline: true)
    }

    /// Records the next version of a book this device changed (B37), in place of `manifest`, the version
    /// the backup made it from. Returns false, recording nothing, when another device's version has arrived
    /// meanwhile: this device takes that one first, keeping its own changed files, and uploads the two
    /// together (`StoreFetch.update`), so no device's change is dropped by a version made without it. The
    /// look and the record are one step of the actor, so no merge comes between them.
    func recordContent(
        _ content: SyncContent, for bookID: UUID, replacing manifest: String?,
        scanned: SyncStamp? = nil, joining: Bool = false
    ) throws -> Bool {
        // Reject a retired scan or a removed row, including a first copy.
        // A removal still in transit will beat the reserved scan time.
        if let scanned, scanned.device != deviceID { return false }
        guard registers.entries[.book(bookID, .presence)]?.value != .null else { return false }
        let key = SyncKey.book(bookID, .content)
        if let manifest {
            guard holdsWinningContent(manifest, of: bookID) else { return false }
        } else if registers.entries[key] != nil {
            return false
        }
        // The version this one was made from may have a time that this device's clock doesn't follow (`maximumAhead`). By
        // the scan's time alone it would win over what was made from it, and the older file come back.
        let after = manifest == nil ? nil : registers.entries[key]?.stamp.next(by: deviceID)
        let stamp = joining ? nil : scanned.map { max($0, after ?? $0) }
        try append(
            [PendingChange(key: key, value: SyncValueCoding.json(content), byHand: false, reserved: stamp)],
            updatingBaseline: true, joining: joining
        )
        return true
    }

    /// The winning content of every book in the registers: the version of each book the store holds now.
    func contents() -> [UUID: SyncContent] {
        Self.contents(in: registers.entries.lazy.map { (key: $0.key, value: $0.value.value) }, entries: registers.entries)
    }

    /// The winning content of every book that no device removed, for the library to bring back a book whose package
    /// is gone (B173). The content of a removed book stays in the registers, and a library can list the book a while
    /// longer: an open one keeps its row until a later sync.
    func contentsOfBooksNotRemoved() -> [UUID: SyncContent] {
        contents().keepingEntries { registers.entries[.book($0.key, .presence)]?.value != .null }
    }

    /// The content this device holds of each book, from the baseline: the version it uploaded itself
    /// (`recordContent`) or took from another device (`didApply`). Where it names another manifest than
    /// `contents()` does, another device's version waits to be taken (B37). `SyncProjection.of` is made
    /// from these.
    func heldContents() -> [UUID: SyncContent] {
        Self.contents(in: baseline.values)
    }

    /// The contents among `values`, by book.
    private static func contents<Values: Sequence>(in values: Values, entries: [SyncKey: SyncEntry] = [:]) -> [UUID: SyncContent]
    where Values.Element == (key: SyncKey, value: JSONValue) {
        var found: [UUID: SyncContent] = [:]
        for (key, value) in values {
            if case .book(let id, .content) = key,
               let content = SyncContent.read(value, checksums: entries[.audioChecksums(id)]?.value) {
                found[id] = content
            }
        }
        return found
    }

    /// The books kept on all devices, from the registers (section 16).
    func keptBookIDs() -> Set<UUID> {
        var kept: Set<UUID> = []
        for (key, entry) in registers.entries {
            if case .book(let id, .keep) = key, entry.value == .bool(true) { kept.insert(id) }
        }
        return kept
    }

    // MARK: Exchanging

    /// Whether a snapshot is due: this device is new, 100 files went by since its last, or a day did.
    private func isSnapshotDue() -> Bool {
        if snapshotDue { return true }
        let device = outbox.device
        if device.lastSeq - (device.lastSnapshotSeq ?? 0) >= snapshotEvery { return true }
        guard let last = device.lastSnapshotAt else { return device.lastSeq > 0 }
        return now().timeIntervalSince(last) >= snapshotInterval && device.lastSeq > (device.lastSnapshotSeq ?? 0)
    }

    /// Verify the writer before publishing a sequence. If a restored copy advertised its next change
    /// first, readers would wait forever for a file the new identity never sends under the old one (B496).
    /// Returns the matching files so the copy needn't download them again.
    private func verifyOwnFolder(_ folder: SyncFolder) async throws -> SyncOutbox.Verification {
        let own = folder.deviceFolder(outbox.device.deviceID)
        var names = try SyncOutbox.changeNames(in: own, using: folder.access)
        // A read can bring more files into view. Verify a changed listing once more, then let
        // the next exchange try a folder that is still changing (B498).
        for _ in 0..<2 {
            // The sequence is the fixed-width prefix of every change and snapshot name.
            let newest = names.max() ?? "", seq = SyncNames.parseChangeFile(newest)?.seq ?? 0
            if seq > outbox.device.lastSeq { throw SyncOutboxConflict.anotherWriter(seq: seq) }
            let verified = try await outbox.verifiedPresent(in: own, using: folder.access, publishing: names)
            // A copy already sent on a previous run can also reveal a different incarnation.
            if !names.isEmpty, !verified.matching.contains(newest),
               let data = try? await folder.access.read(own.appendingPathComponent(newest), within: .seconds(10)),
               let file = try? SyncFormats.decodeChangeFile(data, named: newest),
               file.incarnation != outbox.device.incarnation {
                throw SyncOutboxConflict.anotherWriter(seq: seq)
            }
            names = try SyncOutbox.changeNames(in: own, using: folder.access)
            if names == verified.listed { return verified }
        }
        throw SyncProblem.folderBusy
    }

    /// Writes a snapshot of every value this device knows into the outbox when one is due.
    private func appendSnapshotIfDue() throws {
        guard isSnapshotDue() else { return }
        let seq = try outbox.append(registers.inOrder, kind: .snapshot)
        registers.throughSeq = seq
        try local.saveRegisters(registers)
        try outbox.updateDevice { $0.lastSnapshotSeq = seq; $0.lastSnapshotAt = now() }
        snapshotDue = false
    }

    /// Copies the outbox in, publishes this device, reads the upload states, reads other
    /// devices' new files, and merges them into the registers. Reads are bounded (R2). A
    /// folder problem is thrown after what could be done locally is saved.
    func exchange(in folder: SyncFolder, readsOthers: Bool = true, limits: SyncReadLimits = SyncReadLimits()) async throws -> SyncExchangeResult {
        var result = SyncExchangeResult()
        // A recording may arrive while verification waits. Advertise only the sequence we checked.
        var publishing = outbox.device
        let verified: SyncOutbox.Verification
        do {
            verified = try await verifyOwnFolder(folder)
        } catch is SyncOutboxConflict {
            // Leave both the other writer's files and its device.json alone. Only the new ID publishes.
            try takeNewIdentity()
            result.tookNewIdentity = true
            publishing = outbox.device
            verified = SyncOutbox.Verification()
        } catch {
            // Before publishing we stop at the first unreadable copy. Keep the existing warning
            // for a file that has held up several runs.
            noteUnreadableCopies(1)
            throw error
        }
        let deviceFolder = folder.deviceFolder(publishing.deviceID)
        // Half-made files a crash left beside this device's own are cleared.
        folder.access.sweepPartialFiles(in: deviceFolder)
        // What a file lost here held comes back from its copy in the folder, and is saved before that copy counts as sent.
        // Where there is none, a snapshot takes its place.
        if !verified.recovered.isEmpty {
            registers.merge(verified.recovered)
            try local.saveRegisters(registers)
        }
        if !outbox.isWhole(verified) { snapshotDue = true }
        try appendSnapshotIfDue()
        try outbox.forget(verified.lost)
        do {
            result.filesCopied = try await copyOutbox(into: deviceFolder, using: folder.access, verified: verified)
            // Copying makes a new device's folder. Advertise the sequence captured before the snapshot
            // only once the copies succeeded. A rejected plan must leave the old writer's promise intact
            // even if the retry discovers another writer and takes a new identity (B499).
            try await publishDevice(publishing, in: folder)
            try stopAfter?(.copy)
            result.uploadProblem = try outbox.refreshUploads(in: deviceFolder, using: folder.access)
            try stopAfter?(.upload)
            try outbox.retireUploaded(now: now())
        } catch {
            result.pendingChanges = outbox.pendingChanges
            throw error
        }
        result.pendingChanges = outbox.pendingChanges
        // The iPhone going to the background and the Mac quitting only send (section 7).
        guard readsOthers else { return result }

        let reader = SyncReader(
            folder: folder, ownDeviceID: outbox.device.deviceID, limits: limits,
            looksForEpisodes: registers.entries.keys.contains { $0.feedID != nil },
            looksForFolderOptions: registers.entries.keys.contains { $0.folderID != nil }
        )
        let read = try await reader.read(after: registers.cursors ?? SyncCursors())
        try stopAfter?(.read)
        result.read = read
        var refused = 0
        for entry in read.entries where !clock.observe(entry.stamp, at: now()) { refused += 1 }
        if refused > 0 {
            // One device's clock far ahead must not freeze every device's time: its stamps are merged, but the clock doesn't follow.
            DiagnosticLog.event(.storage, "SYNC_RUN: \(refused) stamps from other devices were more than a day ahead of this clock, which did not follow them") // l10n: no (debug log text)
        }
        // What was read is merged even when a later TextMouth's file was left alone. The registers are saved with the
        // cursors that go with them, and before the older TextMouth's own file of those.
        result.changedKeys = registers.merge(read.entries)
        registers.cursors = read.cursors
        registers.cursors?.areInRegisters = true
        try stopAfter?(.merge)
        try local.saveRegisters(registers)
        try stopAfter?(.registers)
        try local.saveClock(clock)
        try stopAfter?(.clock)
        if let cursors = registers.cursors { try local.saveCursors(cursors) }
        try stopAfter?(.cursors)
        return result
    }

    /// Copies the outbox's files into the device's folder: each copy runs off the actor and is awaited, and the
    /// outbox is marked after, so no change to it spans a wait. A file in the folder under an outbox name is
    /// compared with the outbox's own first; one that stays unreadable for several runs is logged.
    private func copyOutbox(into deviceFolder: URL, using access: any SyncFolderAccess, verified: SyncOutbox.Verification) async throws -> Int {
        let plan = try outbox.copyPlan(into: deviceFolder, using: access, verified: verified)
        // A plan with a file still unverified cannot support publishing the captured sequence.
        guard plan.unreadable.isEmpty else {
            noteUnreadableCopies(plan.unreadable.count)
            throw SyncProblem.folderBusy
        }
        var done = plan.alreadyThere
        do {
            for item in plan.toCopy {
                try await access.copyInOffActor(item.source, to: item.destination)
                done.append(item.seq)
            }
        } catch {
            try? outbox.markCopied(done, now: now())
            throw error
        }
        try outbox.markCopied(done, now: now())
        noteUnreadableCopies(0)
        return plan.toCopy.count
    }

    /// Count both files found during verification and files that arrived after it, once per run.
    private func noteUnreadableCopies(_ count: Int) {
        unreadableRuns = count == 0 ? 0 : unreadableRuns + 1
        if unreadableRuns == 3 {
            DiagnosticLog.event(.storage, "SYNC_RUN: \(count) files of this device in the sync folder have stayed unreadable for three runs") // l10n: no (debug log text)
        }
    }

    /// Publishes the verified device and its pre-snapshot sequence after the copies succeed.
    private func publishDevice(_ device: SyncDeviceState, in folder: SyncFolder) async throws {
        try await folder.publishDevice(SyncDeviceFile(
            formatVersion: SyncFormats.currentVersion, deviceID: device.deviceID, name: identity.name,
            platform: identity.platform, appVersion: identity.appVersion, lastSeq: device.lastSeq, updated: now()
        ))
    }

    // MARK: Applying

    /// What the merged registers do to `library`.
    func application(
        for library: Library, feeds: [Feed]? = nil, rules: SyncRuleFiles = SyncRuleFiles(), voices: Set<String>?,
        feedRecords: [UUID: FeedRecord] = [:],
        audioEdition: @escaping @Sendable (Book) -> AudioEditPlaces.Edition? = { AudioEditHistoryStore.edition(of: $0) }
    ) -> SyncApplication {
        SyncMerge.apply(
            registers, to: library, feeds: feeds, rules: rules, voices: voices, held: heldContents(),
            awaitingConfirmation: heldBookIDs, feedRecords: feedRecords, audioEdition: audioEdition
        )
    }

    /// Last known marks for the first feed listing after a restart.
    func waitingEpisodes() -> [SyncEpisode: SyncEpisodeState] {
        let local = Set(baseline.values.keys.compactMap(\.feedID))
        return SyncMerge.waitingEpisodes(in: registers, for: local.isEmpty ? nil : local)
    }

    /// Takes the values applied to the library into the baseline, key by key, so a change made
    /// meanwhile is still found; and records the entries applying made (same-named folders folded).
    func didApply(_ application: SyncApplication, keys: Set<SyncKey>) throws {
        try stopAfter?(.apply)
        // Of what the library holds instead of the winners' values, only what landed counts: an applied key's own
        // value with its key, and a new row's other values once any key of the row has landed, so the row is there.
        let landedBooks = Set(keys.compactMap(\.bookID)), landedFeeds = Set(keys.compactMap(\.feedID))
        let own = application.ownValues.keepingEntries { key, _ in
            if application.appliedKeys.contains(key) { return keys.contains(key) }
            // A younger folder's local options went with its row to the older one's ID (FU140).
            if let folder = key.folderID { return keys.contains(.folder(folder, .presence)) }
            return key.bookID.map(landedBooks.contains) ?? key.feedID.map(landedFeeds.contains) ?? false
        }
        // The baseline takes the winning entry of each applied key, through `absorbApplied` alone.
        baseline.absorbApplied(keys, from: sharedWinners(for: keys), own: own)
        launchHold.appliedEpisodes(keys)
        // Once anything landed the library is saved, though the record of a single feed can still have failed.
        let refused = application.appliedKeys.subtracting(keys)
        if !keys.isEmpty { baseline.noteSaved(besides: SyncUnsavedRecords(feeds: Set(refused.compactMap(\.subscription)))) }
        // A folder that was folded into another is gone from memory too, and nobody deleted it.
        let folds = application.entriesToRecord.keepingEntries { $0.key.folderID != nil }
        baseline.noteUnsaved(refused, from: sharedWinners(for: refused), own: application.ownValues.merging(folds) { own, _ in own })
        try saveBaseline()
        // A host that deferred the folder change still holds the original
        // row. Publishing the fold now would forget it in the baseline.
        let marks = application.entriesToRecord.keepingEntries { key, _ in
            // The host can have refused a place the listener changed during the merge.
            (key.folderID == nil && !key.isSavedPlace) || keys.contains(key)
        }.sorted(byKey: \.key)
        try append(marks.map { key, value in
            PendingChange(key: key, value: value, byHand: false, answers: latestStamp(answeredBy: key))
        }, updatingBaseline: true)
    }

    /// The rows were saved before their downloads began. Only the file and reading choices that have since landed
    /// belong in the baseline now. Repeating the whole apply could undo a place sent during the download (FU21).
    func didApplyUpdates(_ keys: Set<SyncKey>, saved: Bool) throws {
        guard saved else { return baseline.noteUnsaved(keys, from: registers) }
        baseline.absorbApplied(keys, from: registers)
        try saveBaseline()
    }

    /// Takes into the baseline what no person changed in `row`, whose files a sync has just turned from a text into a
    /// recording or back (`SyncProjection.absorbTurned`).
    func didTurn(_ row: Book) throws {
        baseline.absorbTurned(row) { registers.entries[$0] != nil }
        try saveBaseline()
    }

    /// Records `moved`: some of `places`, which the store has in the words of a book's text, as the recording here has them
    /// (B250). Each answers the word it was made from, so whatever a person did later wins over it, also on a device this
    /// one hasn't heard from. One whose word is no longer the last is left out.
    /// - Returns: Whether any was recorded.
    func recordPlaces(_ moved: [SyncKey: JSONValue], madeFrom places: [SyncKey: JSONValue]) throws -> Bool {
        let answers = moved.sorted(byKey: \.key).compactMap { key, value -> PendingChange? in
            guard let entry = registers.entries[key], entry.value == places[key],
                  !SyncValueCoding.isPlaceInText(value, for: key) else { return nil }
            return PendingChange(key: key, value: value, byHand: false, answers: entry.stamp)
        }
        return try append(answers, updatingBaseline: false) > 0
    }

    /// The stamp of what a merge's mark under `key` answers: the latest word on a folder that was folded into
    /// another, and the removal of a book or a feed that a later change brought back. Nil when the registers hold none.
    /// Stamped with the time instead, the mark would win over what a person has done on another device that this
    /// one hasn't read yet: a folder renamed there would be folded all the same, and a book deleted there again
    /// would come back.
    private func latestStamp(answeredBy key: SyncKey) -> SyncStamp? {
        guard let folder = key.folderID else { return registers.entries[key]?.stamp }
        return [SyncFolderField.presence, .name, .parent].compactMap { registers.entries[.folder(folder, $0)]?.stamp }.max()
    }

    /// The baseline and the device a reader hears must see exactly what the
    /// merge saw, even for a winning episode known by another subscription ID.
    private func sharedWinners(for keys: some Sequence<SyncKey>) -> SyncRegisters {
        let ids = Set(keys.compactMap(\.subscription))
        return ids.isEmpty ? registers : SyncFeedAliases(registers).sharing(registers, with: ids)
    }

    /// The device ID that wrote the winning entry of each of `keys`.
    func writers(of keys: Set<SyncKey>) -> [SyncKey: String] {
        var found: [SyncKey: String] = [:]
        let winners = sharedWinners(for: keys)
        for key in keys { if let entry = winners.entries[key] { found[key] = entry.stamp.device } }
        return found
    }

    /// The rules that stand in more than one version (FR117), for each list.
    func ruleVersions() -> [SyncRuleList: [[String]]] {
        Dictionary(uniqueKeysWithValues: SyncRuleList.allCases.map { ($0, SyncRules.versions(of: $0, in: registers.entries)) })
    }

    // MARK: Counts

    /// Changes still waiting for iCloud Drive to upload.
    func pendingChanges() -> Int { outbox.pendingChanges }

    /// Count the pending uploads and check for files still on this device alone in one look at the outbox.
    func outboxStatus() -> (pending: Int, needsCopy: Bool) {
        (pendingChanges(), outbox.index.items.contains { $0.state == .written })
    }

    /// Whether registers hold an entry for `key`: for tests and the center.
    func entry(for key: SyncKey) -> SyncEntry? { registers.entries[key] }
}
