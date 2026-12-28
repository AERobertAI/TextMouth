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

/// Each other device's last `seq` this device has merged (`cursors.json`).
struct SyncCursors: Codable, Equatable, Sendable {
    /// Device ID to the last `seq` merged from it.
    var merged: [String: Int] = [:]
}

/// The files a device keeps for itself in `Sync/<store id>/` of its data
/// directory, on its own disk (section 3): `device.json`, `clock.json`,
/// `cursors.json`, `registers.json`, `baseline.json`, and the outbox's
/// folders. Every write is atomic; a file that is missing or doesn't decode
/// reads as nothing, so a crash leaves a state the next run can repair.
struct SyncLocalFiles: Sendable {
    /// `Sync/<store id>/`: this store's folder.
    let root: URL
    /// A detached store has no authority to date a library, even if another is open.
    private var dataDirectory: URL?

    /// The number that reached disk for this store's library, including when a later checkpoint is still waiting.
    var savedIndexNumber: Int64? {
        dataDirectory.flatMap { LibraryPersistenceService.savedIndexNumber(in: $0, forSync: true) }
    }

    /// The files of the store `storeID` under `syncFolder` (`TextMouthPaths.syncDir`).
    init(syncFolder: URL, storeID: UUID) {
        root = syncFolder.appendingPathComponent(SyncNames.id(storeID), isDirectory: true)
    }

    /// The files of the store `storeID` in the data directory `dataDirectory`.
    init(dataDirectory: URL, storeID: UUID) {
        self.init(syncFolder: dataDirectory.appendingPathComponent(TextMouthPaths.syncFolderName, isDirectory: true), storeID: storeID)
        self.dataDirectory = dataDirectory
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

    /// The clock, or a new one for `device`.
    func loadClock(device: String) -> SyncClock { read(SyncClock.self, at: clockURL) ?? SyncClock(device: device) }
    /// Saves the clock.
    func saveClock(_ clock: SyncClock) throws { try write(clock, to: clockURL) }

    /// The merge cursors.
    func loadCursors() -> SyncCursors { read(SyncCursors.self, at: cursorsURL) ?? SyncCursors() }
    /// Saves the merge cursors.
    func saveCursors(_ cursors: SyncCursors) throws { try write(cursors, to: cursorsURL) }

    /// The registers, empty before the first merge.
    func loadRegisters() -> SyncRegisters {
        let registers = read(SyncRegisters.self, at: registersURL) ?? SyncRegisters()
        log(laterItems: registers.laterEntries, in: registersURL)
        return registers
    }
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

    /// The selected store in this particular library. With sync off, read no sync files (R1).
    private static func selected(in dataDirectory: URL, preferences: UserDefaults) -> (files: SyncLocalFiles, storeID: UUID)? {
        guard SyncPreferences.bookmark.read(from: preferences) != nil,
              let storeID = SyncPreferences.storeID.read(from: preferences) else { return nil }
        return (SyncLocalFiles(dataDirectory: dataDirectory, storeID: storeID), storeID)
    }

    /// The arrangement used for a rebuild (B98), including stores predating the index number.
    static func lastRecordedLibrary(in dataDirectory: URL, preferences: UserDefaults) -> SyncProjection? {
        selected(in: dataDirectory, preferences: preferences)?.files.recordedArrangement()
    }

    /// Only this installation's own complete local record can supersede a readable index.
    /// Its registers supply removal marks the baseline has forgotten, never unapplied values.
    struct IndexRecord {
        let storeID: UUID
        let baseline: SyncProjection
        let removals: [SyncKey: SyncEntry]
        /// A receipt can predate the physical move. The repair also checks the
        /// package before letting one stand for a locally removed row (B136).
        let requested: Set<UUID>

        /// Put this device's recorded values over the old rows, without touching their packages.
        /// - Parameter found: Books whose packages are in the library's folder. A removal takes the package away, so
        ///   one that is there was put back since, as from the Trash. It is a book again, as at any launch.
        func restoring(_ library: Library, keeping found: Set<UUID> = []) -> Library {
            baseline.restoringOlderIndex(library, removals: removals.filter { key, _ in !(key.bookID.map(found.contains) ?? false) })
        }

        /// Whether the book `id` was in the library this device last recorded.
        func lists(_ id: UUID) -> Bool { baseline.values[.book(id, .presence)] == .bool(true) }
    }

    /// Read the local record only if it can settle the question about this index.
    /// The ordinary launch reads just the number, never the entries or the shared folder.
    /// Equal numbers also cover a library saved by 0.6.11–0.6.17, which passes the number through.
    static func indexRecord(
        in dataDirectory: URL, preferences: UserDefaults, newerThan indexNumber: Int64
    ) -> IndexRecord? {
        guard let (files, storeID) = selected(in: dataDirectory, preferences: preferences),
              let installation = SyncPreferences.installID.read(from: preferences) else { return nil }
        return DatalessFiles.withoutDownloading {
            guard let data = try? Data(contentsOf: files.baselineURL, options: .mappedIfSafe),
                  let number = Library.IndexNumber.taken(from: data).number, number > indexNumber,
                  let device = files.loadDevice(), device.installID == installation,
                  SyncCenterEnvironment.liveLocate(dataDirectory) == .local,
                  let baseline = try? SyncValueCoding.makeDecoder().decode(SyncProjection.self, from: data),
                  baseline.hasLibraryRecord else { return nil }
            let registers = files.loadRegisters()
            // A receipt from before a recovery cannot undo the return of the book.
            let requested = (try? files.removalIDs())?.compactMap { id -> UUID? in
                guard let request = files.removal(id, device: device),
                      baseline.values[.book(request.book, .presence)] == .bool(true),
                      let presence = registers.entries[.book(request.book, .presence)],
                      presence.value == .bool(true), presence.stamp <= request.stamp else { return nil }
                return request.book
            }
            return IndexRecord(storeID: storeID, baseline: baseline, removals: registers.indexRemovals, requested: Set(requested ?? []))
        }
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
