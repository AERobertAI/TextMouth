import Foundation
import TextMouthBase

// MARK: - The Device's Own Sync Files (FR43)

/// What `device.json` of the device's own folder holds (section 3): who this
/// device is in the store, and the last change file it numbered.
struct SyncDeviceState: Codable, Equatable, Sendable {
    /// The device's ID in the store: a lower-case UUID.
    var deviceID: String
    /// Changes when a copy of the library is told from the original (a
    /// restore or a copy on one install), together with `deviceID`.
    var incarnation: UUID
    /// The install that made this state (`SyncPreferences.installID`).
    var installID: String
    /// The `seq` of the last change file or snapshot this device numbered.
    var lastSeq: Int
    /// The `seq` of this device's newest snapshot, and when it was made: a snapshot is due after 100 files, or a day.
    var lastSnapshotSeq: Int?
    var lastSnapshotAt: Date?
    /// Whether this device has recorded its library into the store (its first record is a joining one).
    var hasRecordedLibrary: Bool?
    /// Whether this device has recorded its books' shared values into the store (FU25): its first record
    /// of them, at the upgrade that brought them, is stamped as a joining one, so the choices every book
    /// already held never outrank a choice a person makes on another device afterwards.
    var hasRecordedSharedValues: Bool?
    /// The lists of rules this device has recorded into the store (FR117), by name (`SyncRuleList`): the
    /// first record of each is a joining one, as the shared values' is.
    var recordedRuleLists: [String]?
}

/// Each other device's last `seq` this device has merged: in `registers.json`, and in `cursors.json` for TextMouth 0.6.21 and
/// earlier.
struct SyncCursors: Codable, Equatable, Sendable {
    /// Device ID to the last `seq` merged from it.
    var merged: [String: Int] = [:]
    /// The devices whose files were read with what belongs to an episode (FR56). TextMouth 0.6.19 and earlier left those
    /// entries out, and wrote no such list (`SyncReader.readAgain`).
    var withEpisodes: Set<String>?
    /// Whether `registers.json` was saved with these. A file there without any is then older, and they don't count (B485).
    var areInRegisters: Bool?
    /// The devices whose files were read with the folders' listening options (FU140), which TextMouth 0.6.21 and earlier
    /// left out: read once more, they bring the choices made there now, and not with a snapshot up to a day later.
    var withFolderOptions: Set<String>?
}

/// The files a device keeps for itself in `Sync/<store id>/` of its data
/// directory, on its own disk (section 3): `device.json`, `clock.json`,
/// `cursors.json`, `registers.json`, `baseline.json`, and the outbox's
/// folders. Every write is atomic; a file that is missing or doesn't decode
/// reads as nothing, so a crash leaves a state the next run can repair.
struct SyncLocalFiles: Sendable {
    /// `Sync/<store id>/`: this store's folder.
    let root: URL

    /// The files of the store `storeID` under `syncFolder` (`TextMouthPaths.syncDir`).
    init(syncFolder: URL, storeID: UUID) {
        root = syncFolder.appendingPathComponent(SyncNames.id(storeID), isDirectory: true)
    }

    /// The files of the store `storeID` in the data directory `dataDirectory`.
    init(dataDirectory: URL, storeID: UUID) {
        self.init(syncFolder: dataDirectory.appendingPathComponent(TextMouthPaths.syncFolderName, isDirectory: true), storeID: storeID)
    }

    /// The files kept in `root`, for tests that make their own folder.
    init(root: URL) {
        self.root = root
    }

    // MARK: Paths

    /// `device.json`.
    var deviceURL: URL { root.appendingPathComponent("device.json") }
    /// `clock.json`.
    var clockURL: URL { root.appendingPathComponent("clock.json") }
    /// `cursors.json`.
    var cursorsURL: URL { root.appendingPathComponent("cursors.json") }
    /// `registers.json`.
    var registersURL: URL { root.appendingPathComponent("registers.json") }
    /// `baseline.json`.
    var baselineURL: URL { root.appendingPathComponent("baseline.json") }
    /// `Outbox/`: change files and snapshots not yet known to be uploaded.
    var outboxFolder: URL { root.appendingPathComponent("Outbox", isDirectory: true) }
    /// `outbox.json`: each outbox file's state.
    var outboxIndexURL: URL { root.appendingPathComponent("outbox.json") }
    /// `Staging/`: files being made, moved in when whole.
    var stagingFolder: URL { root.appendingPathComponent("Staging", isDirectory: true) }

    // MARK: Book removals pending the recorder (B136)

    /// Private to this installation. Older versions ignore this directory.
    /// Each request has its own name so completing an older snapshot cannot
    /// discard a second removal of a book recovered in the meantime.
    struct Removal: Codable, Sendable {
        let id: UUID
        let book: UUID
        let incarnation: UUID
        let stamp: SyncStamp
        /// Once held, recovering another book cannot confirm this one.
        var held = false
    }

    private var removals: URL { root.appendingPathComponent("Removals", isDirectory: true) }

    /// Snapshot the names together with the library on the main actor.
    /// Reading the records themselves is the engine's work.
    func removalIDs() throws -> Set<UUID> {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: removals.path)
            return Set(names.compactMap(UUID.init(uuidString:)))
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    /// Require the identity and file name to match before accepting a receipt.
    func removal(_ id: UUID, device: SyncDeviceState) -> Removal? {
        guard let request = read(Removal.self, at: removals.appendingPathComponent(id.uuidString)),
              request.id == id, request.incarnation == device.incarnation,
              request.stamp.device == device.deviceID else { return nil }
        return request
    }

    /// Keep the hold across launches even if enough books come back
    /// that what remains would fit below the threshold.
    func hold(_ request: Removal) throws {
        guard !request.held else { return }
        var held = request
        held.held = true
        try SavedFile.write(SyncFormats.encode(held), to: removals.appendingPathComponent(held.id.uuidString))
    }

    /// Only a file this device wrote is retired. A leftover keeps its original
    /// stamp, so replay cannot override a later recovery.
    func finishRemoval(_ id: UUID) {
        try? FileManager.default.removeItem(at: removals.appendingPathComponent(id.uuidString))
    }

    /// Takes back the removals held for a Sync Now that never came. Once this store is joined again, their books are put
    /// back, as any book is that is missing here.
    func forgetHeldRemovals() {
        guard let device = loadDevice(), let requests = try? removalIDs() else { return }
        for id in requests where removal(id, device: device)?.held == true { finishRemoval(id) }
    }

    /// Put the person's request on disk before touching the package. The
    /// local clock dates it now even if the app next opens several days later.
    ///
    /// The removal never waits for its receipt: a full disk refuses the file, and is a reason to delete books. The
    /// receipt is then written once the package is gone. A device with no state has recorded nothing to take back.
    /// - Parameter write: writes the receipt; a test gives its own.
    func removing<T>(
        _ book: UUID, at date: Date, write: (Data, URL) throws -> Void = SavedFile.write,
        perform: () throws -> T
    ) throws -> T {
        guard let device = loadDevice() else { return try perform() }
        var clock = loadClock(device: device.deviceID)
        let request = Removal(id: UUID(), book: book, incarnation: device.incarnation, stamp: clock.next(at: date))
        func writeReceipt() throws {
            try FileManager.default.createDirectory(at: removals, withIntermediateDirectories: true)
            try write(SyncFormats.encode(request), removals.appendingPathComponent(request.id.uuidString))
        }
        let isWritten = (try? writeReceipt()) != nil
        do {
            let result = try perform()
            if !isWritten {
                do { try writeReceipt() } catch {
                    DiagnosticLog.event(.storage, "SYNC_RUN: the removal of \(book) could not be noted, so sync will not send it: \(error)") // l10n: no (debug log text)
                }
            }
            return result
        } catch {
            finishRemoval(request.id)
            throw error
        }
    }

    // MARK: Reading and writing

    /// Makes `root` and its folders if they are missing.
    func prepare() throws {
        for folder in [root, outboxFolder, stagingFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    /// The value of `type` in the file at `url`, or nil when the file is missing or doesn't decode.
    func read<T: Decodable>(_ type: T.Type, at url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? SyncValueCoding.makeDecoder().decode(type, from: data)
    }

    /// Writes `value` atomically at `url`, making the folder first.
    func write<T: Encodable>(_ value: T, to url: URL) throws {
        try prepare()
        try SavedFile.write(SyncFormats.encode(value), to: url)
    }

    /// The device's state, or nil before it joined.
    func loadDevice() -> SyncDeviceState? { read(SyncDeviceState.self, at: deviceURL) }
    /// Saves the device's state.
    func saveDevice(_ state: SyncDeviceState) throws { try write(state, to: deviceURL) }

    /// The clock of `device`. An older file put back can be of the ID this device had before: only its time counts.
    func loadClock(device: String) -> SyncClock { SyncClock(device: device, after: read(SyncClock.self, at: clockURL)) }
    /// Saves the clock.
    func saveClock(_ clock: SyncClock) throws { try write(clock, to: clockURL) }

    /// The merge cursors.
    func loadCursors() -> SyncCursors { read(SyncCursors.self, at: cursorsURL) ?? SyncCursors() }
    /// Saves the merge cursors.
    func saveCursors(_ cursors: SyncCursors) throws { try write(cursors, to: cursorsURL) }

    /// Keep a missing or damaged file distinct from valid registers with no entries. Only the latter
    /// can still vouch for the saved peer cursors (B418).
    func savedRegisters() -> SyncRegisters? {
        guard let registers = read(SyncRegisters.self, at: registersURL) else { return nil }
        log(laterItems: registers.laterEntries, in: registersURL)
        return registers
    }

    /// The known entries for callers that don't advance cursors.
    func loadRegisters() -> SyncRegisters { savedRegisters() ?? SyncRegisters() }

    /// Saves the registers.
    func saveRegisters(_ registers: SyncRegisters) throws { try write(registers, to: registersURL) }

    /// The baseline, empty before the first record.
    func loadBaseline() -> SyncProjection {
        let baseline = read(SyncProjection.self, at: baselineURL) ?? SyncProjection()
        log(laterItems: baseline.laterItems, in: baselineURL)
        return baseline
    }

    /// Says in the debug log that `file` holds `items` of a later TextMouth, if it does.
    private func log(laterItems items: [JSONValue], in file: URL) {
        if let line = Self.line(aboutLaterItems: items, in: file) { DiagnosticLog.event(.storage, line) }
    }

    /// The debug log's line about `items`, which a later TextMouth left in `file` (`SyncOwnList`): how many keys, and
    /// of which kinds. Nil when there are none.
    static func line(aboutLaterItems items: [JSONValue], in file: URL) -> String? {
        items.isEmpty ? nil : "SYNC_RUN: \(file.lastPathComponent) holds keys of a later TextMouth, passed by and kept: \(SyncKey.kinds(of: items))" // l10n: no (debug log text)
    }

    /// The files in `dataDirectory` of the store this device joined. Nil while sync is off, when nothing is read (R1).
    private static func ofJoinedStore(in dataDirectory: URL, preferences: UserDefaults) -> SyncLocalFiles? {
        guard SyncPreferences.bookmark.read(from: preferences) != nil,
              let storeID = SyncPreferences.storeID.read(from: preferences) else { return nil }
        return SyncLocalFiles(dataDirectory: dataDirectory, storeID: storeID)
    }

    /// The library of `dataDirectory` as the sync last recorded it on this device: the baseline of the store this
    /// device joined. Nil while sync is off, and before the first record.
    static func lastRecordedLibrary(in dataDirectory: URL, preferences: UserDefaults) -> SyncProjection? {
        ofJoinedStore(in: dataDirectory, preferences: preferences)?.recordedArrangement()
    }

    /// Forgets that record in every store this device ever joined, where library.json has to be made again without what it
    /// held while sync is off (FU132). With sync on the record gives it back. Off, it may be long out of date, but once a
    /// store is joined again it is what the library is measured against: an emptied Reading List and folders with new IDs
    /// would go to every device as the listener's changes. Without it this device joins as a new one, which takes nothing
    /// from the others, and has the list and the feeds' folders from them.
    static func forgetLibraryWhileOff(in dataDirectory: URL, preferences: UserDefaults) {
        guard ofJoinedStore(in: dataDirectory, preferences: preferences) == nil else { return }
        let stores = dataDirectory.appendingPathComponent(TextMouthPaths.syncFolderName, isDirectory: true)
        for store in (try? FileManager.default.contentsOfDirectory(at: stores, includingPropertiesForKeys: nil)) ?? [] {
            do {
                try SyncLocalFiles(root: store).forgetLibrary()
            } catch {
                DiagnosticLog.event(.storage, "SYNC_RUN: the record of a lost library is still in \(store.lastPathComponent): \(error)") // l10n: no (debug log, English)
            }
        }
    }

    /// Takes the library out of the baseline, which then holds only which versions of the books' contents are here.
    func forgetLibrary() throws {
        var baseline = loadBaseline()
        guard baseline.hasLibraryRecord else { return }
        baseline.keepOnlyContent()
        try saveBaseline(baseline)
    }

    /// The number of the library.json beside which that record was saved (B120): every launch asks, so nothing else of the
    /// baseline is read, which has megabytes for a large library. Nil also for a record from before 0.6.19.
    static func recordedIndexNumber(in dataDirectory: URL, preferences: UserDefaults) -> Int64? {
        guard let files = ofJoinedStore(in: dataDirectory, preferences: preferences) else { return nil }
        return DatalessFiles.withoutDownloading {
            (try? Data(contentsOf: files.baselineURL, options: .mappedIfSafe)).flatMap { Library.IndexNumber.find(in: $0, [])?.number }
        }
    }

    /// The number of this library's index now, while this process has it open.
    var indexNumber: Int64? {
        LibraryPersistenceService.indexNumber(in: root.deletingLastPathComponent().deletingLastPathComponent())
    }

    /// The recovery source for an already selected store. A missing
    /// baseline can still leave the local registers intact.
    func recordedArrangement() -> SyncProjection? {
        let baseline = loadBaseline()
        if baseline.hasLibraryRecord { return baseline }
        return SyncProjection.arrangement(from: loadRegisters())
    }
    /// Saves the baseline.
    func saveBaseline(_ baseline: SyncProjection) throws { try write(baseline, to: baselineURL) }
}
