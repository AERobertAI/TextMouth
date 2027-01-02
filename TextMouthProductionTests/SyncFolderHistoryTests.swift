import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Two or three devices over one made-up folder, each with a real engine and its own files, in a random order of edits and syncs.
/// Meanwhile writes fail, TextMouth stops after any step, a file of a device's own is lost or an older one put back, the drive
/// is full or holds a file busy, and the folder changes while a device reads it. It looks for what no single case shows
/// (B485, B495): after enough quiet syncs
/// - every device holds the same entries, and so does one that joins only then,
/// - each value is the last one a person chose, in every library too, and all name the same authors and narrators (B395, FR133),
/// - nobody waits for a change that is nowhere, and nothing more goes out.
@MainActor
private final class SyncFolderHistory {
    typealias F = SyncTestFixtures

    /// Thrown at the step after which TextMouth stops.
    private struct Stop: Error {}

    /// What a person chose on one device. Its stamp lies between the moment it was made and the first record that is known to
    /// have worked, since a write can fail on either side of the outbox.
    private struct Edit {
        let key: SyncKey
        let value: JSONValue
        let device: Int
        let made: TimeInterval
        var noted = TimeInterval.infinity
        /// Whether the rules let it go: it had not reached the folder when its device lost its place in the store.
        var mayBeGone = false
    }

    /// One installation, with a library that is always saved.
    private struct Device {
        let files: SyncLocalFiles
        let identity: SyncDeviceIdentity
        var library: Library
        var engine: SyncEngine?
        /// What its own files held at earlier moments, by their path in its folder.
        var earlier: [String: [Data]] = [:]
        /// Its ID in the store, and whether it may take another: its device.json was lost, or a file of an earlier ID came back.
        var id = ""
        var mayTakeNewID = false
        /// One misfortune at a time: a whole sync has to end before the next file is lost.
        var isHurt = false
        /// Whether its library is yet to be recorded in the store. What was typed until then is as old as the book.
        var isJoining = true
        /// Whether TextMouth has just started there, and its library is yet to be recorded.
        var isStarting = true
    }

    /// What goes wrong while one sync or record is going.
    private enum Trouble {
        case none, stop(SyncStep), fullDisk(outbox: Bool), fullDrive(after: Int), busy(String), meanwhile(Int, readOf: String)
    }

    private let drive: SyncTestDrive
    private let folder: SyncFolder
    private let time = OSAllocatedUnfairLock<TimeInterval>(initialState: 1_800_000_000)
    private var random: SyncSeededGenerator
    private var devices: [Device] = []
    private var edits: [Edit] = []
    private let books: [UUID]
    /// The folder whose listening options are chosen too (FU140), or nil in a history without one.
    private let shelf: UUID?
    /// What happened, for a failure's report.
    private(set) var log: [String] = []

    /// Devices that held the same three books before they joined, and the same folder in a history `withFolder`.
    init(seed: UInt64, root: URL, withFolder: Bool) throws {
        random = SyncSeededGenerator(seed: seed)
        drive = SyncTestDrive(root: root.appendingPathComponent("cloud", isDirectory: true))
        folder = SyncFolder(root: drive.root, access: drive)
        books = (1...3).map(F.id)
        shelf = withFolder ? F.id(9) : nil
        let library = F.library(
            books: books.map { F.book(id: $0, title: "First") }, folders: shelf.map { [BookFolder(id: $0, name: "Talks")] } ?? []
        )
        for number in 0..<Int.random(in: 2...3, using: &random) {
            devices.append(device(number, root: root, library: library))
            openInPlace(number)
        }
    }

    /// Opens the new installation `number` with an ID that comes after those of the ones before. The order of the IDs, which
    /// are random, decides between equal stamps and whose files are read first: a seed would play differently each time.
    private func openInPlace(_ number: Int) {
        for _ in 0..<200 {
            open(number)
            let id = devices[number].files.loadDevice()?.deviceID ?? ""
            if let digit = Int(id.prefix(1), radix: 16), digit / 6 == number { return }
            try? FileManager.default.removeItem(at: devices[number].files.root)
        }
    }

    /// The installation `number`, not open yet.
    private func device(_ number: Int, root: URL, library: Library) -> Device {
        let name = "device-\(number)"
        return Device(
            files: SyncLocalFiles(root: root.appendingPathComponent(name, isDirectory: true)),
            identity: SyncDeviceIdentity(name: name, platform: "test", appVersion: "0.6.22", installID: name), library: library
        )
    }

    /// The time, which every event moves on.
    private var now: TimeInterval { time.withLock { $0 } }

    // MARK: What a device does

    /// Opens sync on the device `at`, as a launch does, and as the next sync does after one that failed.
    private func open(_ at: Int) {
        devices[at].isStarting = true
        do {
            devices[at].engine = try SyncEngine(
                local: devices[at].files, identity: devices[at].identity,
                now: { [time] in Date(timeIntervalSince1970: time.withLock { $0 }) }
            )
        } catch {
            log.append("  could not open: \(error)")
            devices[at].engine = nil
        }
    }

    /// Records the library as it is now. What the person chose before this is then surely in the outbox.
    private func record(_ at: Int, with engine: SyncEngine) async throws {
        let made = edits.indices.filter { edits[$0].device == at && edits[$0].noted == .infinity }
        try await engine.record(library: devices[at].library)
        for index in made { edits[index].noted = now }
        devices[at].isJoining = false
        devices[at].isStarting = false
    }

    /// A person types a title with the narrators, or an author with the translators, or changes Keep on All Devices, and the
    /// recorder writes it down.
    private func edit(_ at: Int, _ trouble: Trouble = .none) async {
        if let shelf, Bool.random(using: &random) { return await chooseOption(of: shelf, at, trouble) }
        guard let book = books.randomElement(using: &random) else { return }
        if Int.random(in: 0..<4, using: &random) == 0 {
            if devices[at].engine == nil { open(at) }
            guard let engine = devices[at].engine else { return }
            let keep = Bool.random(using: &random)
            log.append("\(at) keeps \(book.uuidString.suffix(1)): \(keep)")
            edits.append(Edit(key: .book(book, .keep), value: .bool(keep), device: at, made: now))
            let index = edits.count - 1
            await during(trouble, at) {
                do {
                    try await engine.recordKeep(keep, for: [book])
                    self.edits[index].noted = self.now
                } catch {
                    // The person is told that it didn't work. It may be in the outbox all the same.
                    self.log.append("  failed: \((error as NSError).code)")
                    self.edits[index].mayBeGone = true
                }
            }
            return
        }
        // As the metadata editor saves it: a name that no person typed gives way to any that one did.
        let isTitle = Bool.random(using: &random), number = edits.count
        let name = "\(isTitle ? "Title" : "Author") \(number)", names = ["Eva Lund \(number)", "Bo Park"]
        let detail: Book.MetadataField = isTitle ? .narrator : .translators, credit = names.joined(separator: isTitle ? ", " : "\n")
        log.append("\(at) types for \(book.uuidString.suffix(1)): \(name)")
        devices[at].library.edit(book) { row in
            var lists = row.namedDetails
            if isTitle { lists.setNarrators(names) }
            row.applyMetadataEdit(Book.MetadataEdit(
                opened: [isTitle ? .title : .author: isTitle ? row.title : row.author, detail: row.details[detail] ?? ""],
                saved: [isTitle ? .title : .author: name, detail: credit], before: row.namedDetails, after: lists
            ))
        }
        for (key, value) in [(SyncKey.book(book, isTitle ? .title : .author), name), (.bookValue(book, name: detail.rawValue), credit)] {
            edits.append(Edit(key: key, value: .string(value), device: at, made: now, mayBeGone: devices[at].isJoining))
        }
        await noteLibrary(at, trouble)
    }

    /// A person chooses another listening option for the folder `shelf`, or the one in Settings again (FU140). TextMouth has
    /// recorded its library before, at its start. There are few options, so the first record after a start can't tell a choice
    /// from what a merge put there (`SyncMerge.changesOfAMerge`).
    private func chooseOption(of shelf: UUID, _ at: Int, _ trouble: Trouble) async {
        if devices[at].isStarting { await noteLibrary(at, .none) }
        let field: SyncFolderField = Bool.random(using: &random) ? .continuation : .skipsFinished
        let all: [JSONValue] = field == .skipsFinished ? [.bool(false)] : ReadingList.Continuation.allCases.map { .string($0.rawValue) }
        let held = option(field, of: shelf, in: devices[at].library)
        guard let value = (all + [.null]).filter({ $0 != held }).randomElement(using: &random),
              let row = devices[at].library.folders.firstIndex(where: { $0.id == shelf }) else { return }
        log.append("\(at) chooses \(field): \(value)")
        SyncFolderOptions.set(field, to: value, in: &devices[at].library.folders[row].listeningOptions)
        let key = SyncKey.folder(shelf, field)
        // Where no record of a choice got through and it is set back, nobody can tell that there was one.
        let isSetBack = value == devices[at].files.loadBaseline().values[key] ?? .null
        for index in edits.indices where isSetBack && edits[index].key == key && edits[index].device == at && edits[index].noted == .infinity {
            edits[index].mayBeGone = true
        }
        edits.append(Edit(key: key, value: value, device: at, made: now, mayBeGone: devices[at].isJoining || isSetBack))
        await noteLibrary(at, trouble)
    }

    /// The option `field` of the folder `id` in `library`: null where it is as in Settings, and nil without the folder.
    private func option(_ field: SyncFolderField, of id: UUID, in library: Library) -> JSONValue? {
        library.folders.first { $0.id == id }.map { SyncFolderOptions.value(of: field, in: $0.listeningOptions) }
    }

    /// The device `at`, updated to a TextMouth that reads every author and narrator, finds more of them in the books' files, as
    /// `applyMetadataReadings` does: what a person typed stays (B395).
    private func readAuthors(_ at: Int, _ trouble: Trouble) async {
        log.append("\(at) reads the authors")
        for book in books {
            devices[at].library.edit(book) { row in
                if !row.fieldsEditedByHand.contains(.author) { row.details.authors = [row.author, "Bo Park", "Cy Dunn"] }
                if !row.fieldsEditedByHand.contains(.narrator) {
                    row.details[.narrator] = "Di Falk, Bo Park"
                    row.details.narrators = ["Di Falk", "Bo Park"]
                }
            }
        }
        await noteLibrary(at, trouble)
    }

    /// The recorder notes what changed in the library of the device `at`.
    private func noteLibrary(_ at: Int, _ trouble: Trouble) async {
        if devices[at].engine == nil { open(at) }
        guard let engine = devices[at].engine else { return }
        await during(trouble, at) {
            do { try await self.record(at, with: engine) } catch { self.log.append("  failed: \((error as NSError).code)") }
        }
    }

    /// One whole sync, as `SyncCenter` goes about it. Returns why it didn't get to its end.
    @discardableResult
    private func sync(_ at: Int, _ trouble: Trouble = .none) async -> String? {
        log.append("\(at) syncs")
        if devices[at].engine == nil { open(at) }
        guard let engine = devices[at].engine else { return "sync does not open" }
        var failure: String?
        await during(trouble, at) {
            do {
                try await self.record(at, with: engine)
                let result = try await engine.exchange(in: self.folder)
                if !result.read.notArrived.isEmpty { failure = "waits for \(result.read.notArrived)" }
                try await self.record(at, with: engine)
                let start = self.devices[at].library
                let application = await engine.application(for: start, voices: nil)
                self.devices[at].library = application.library
                try await engine.didApply(application, keys: application.appliedKeys)
                try await engine.settleLaunch(library: application.library)
            } catch {
                failure = "\(error)"
            }
        }
        if let failure { log.append("  \(failure)") } else { devices[at].isHurt = false }
        return failure
    }

    /// Runs `body` on the device `at` while `trouble` lasts. After a stop TextMouth starts again.
    private func during(_ trouble: Trouble, _ at: Int, _ body: () async -> Void) async {
        let files = devices[at].files
        switch trouble {
        case .none:
            await body()
        case .stop(let step):
            log.append("  and stops after \(step.rawValue)")
            await devices[at].engine?.setStopAfter { if $0 == step { throw Stop() } }
            await body()
            await devices[at].engine?.setStopAfter(nil)
            open(at)
        case .fullDisk(let outbox):
            log.append("  with no room \(outbox ? "in the outbox" : "beside it")")
            let path = (outbox ? files.outboxFolder : files.root).path
            try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
            await body()
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        case .fullDrive(let count):
            log.append("  with a full drive after \(count)")
            drive.failCopies(after: count)
            await body()
            drive.failCopies(after: nil)
        case .busy(let name):
            log.append("  while \(name) is busy")
            drive.setBusy(name)
            await body()
            drive.setBusy(name, false)
        case .meanwhile(let other, let name):
            log.append("  and as \(name) is read, \(other) acts")
            drive.atNextRead(of: name) { [weak self] in
                guard let self else { return }
                // A record can come during a device's own sync too, but never a second sync.
                await edit(other)
                if other != at { await sync(other) }
            }
            await body()
            drive.atNextRead(of: name) {}
        }
    }

    // MARK: What befalls its files

    /// The files of the device `at` by their path in its folder.
    private func ownFiles(_ at: Int) -> [String] {
        let files = devices[at].files
        let outbox = (try? FileManager.default.contentsOfDirectory(atPath: files.outboxFolder.path)) ?? []
        return ["device.json", "clock.json", "cursors.json", "registers.json", "baseline.json", "outbox.json"]
            + outbox.sorted().map { "Outbox/" + $0 }
    }

    /// Notes what the files hold now, for an older one to be put back later.
    private func keepCopies(_ at: Int) {
        for name in ownFiles(at) {
            guard let data = try? Data(contentsOf: devices[at].files.root.appendingPathComponent(name)),
                  devices[at].earlier[name]?.last != data else { continue }
            devices[at].earlier[name, default: []].append(data)
        }
    }

    /// Takes away one file of the device `at`, or puts an older one in its place, while TextMouth is closed there, or open.
    private func hurt(_ at: Int) {
        guard !devices[at].isHurt, let name = devices[at].earlier.keys.sorted().randomElement(using: &random),
              let older = devices[at].earlier[name]?.randomElement(using: &random) else { return }
        devices[at].isHurt = true
        let url = devices[at].files.root.appendingPathComponent(name)
        let isLost = Bool.random(using: &random), isOpen = name.hasPrefix("Outbox/") && Bool.random(using: &random)
        log.append("\(at) \(isLost ? "loses" : "has an older") \(name)\(isOpen ? " while open" : "")")
        if isLost { try? FileManager.default.removeItem(at: url) } else { try? older.write(to: url) }
        // An outbox file of an ID that it had before is another writer's too, whenever it is found (B487).
        let files = devices[at].files
        let writer = name.hasPrefix("Outbox/") ? files.read(SyncChangeFile.self, at: url)?.deviceID : files.loadDevice()?.deviceID
        if isLost ? name == "device.json" : writer != devices[at].id { devices[at].mayTakeNewID = true }
        // Without the record of what was sent, a choice that had not been noted is as old as the book (`joiningStamp`).
        if name == "baseline.json" {
            devices[at].isJoining = isLost || !devices[at].files.loadBaseline().hasLibraryRecord
            for index in edits.indices where edits[index].device == at && edits[index].noted == .infinity { edits[index].mayBeGone = true }
        }
        if !isOpen { open(at) }
    }

    /// Whether a change file of the folder holds `edit`.
    private func isShared(_ edit: Edit) throws -> Bool {
        for device in (try? folder.deviceIDs()) ?? [] {
            for item in try drive.list(folder.deviceFolder(device)) where SyncNames.parseChangeFile(item.name) != nil {
                let data = try Data(contentsOf: folder.deviceFolder(device).appendingPathComponent(item.name))
                let wall = SyncClock.milliseconds(of: Date(timeIntervalSince1970: edit.made))
                if try SyncFormats.decodeChangeFile(data, named: item.name).entries
                    .contains(where: { $0.key == edit.key && $0.value == edit.value && $0.stamp.wall >= wall }) { return true }
            }
        }
        return false
    }

    /// A device that has a new ID since it was last looked at joined again with its library. Returns what is wrong with that.
    private func findNewID(_ at: Int) async throws -> String? {
        guard let id = await devices[at].engine?.deviceID, id != devices[at].id else { return nil }
        let wasKnown = !devices[at].id.isEmpty
        devices[at].id = id
        guard wasKnown else { return nil }
        log.append("  \(at) has a new ID")
        guard devices[at].mayTakeNewID else { return "a new ID for no reason" }
        devices[at].mayTakeNewID = false
        devices[at].isJoining = true
        for index in edits.indices where edits[index].device == at && !edits[index].mayBeGone {
            edits[index].mayBeGone = try !isShared(edits[index])
        }
        return nil
    }

    // MARK: A history

    /// A trouble for the next act of the device `at`, more often none.
    private func trouble(_ at: Int) -> Trouble {
        // In an order of their own, not that of the devices' IDs: one that is new is random (`openInPlace`).
        let shared = ([SyncNames.deviceFile] + ((try? folder.deviceIDs()) ?? []).flatMap { device in
            ((try? drive.list(folder.deviceFolder(device))) ?? []).map(\.name).suffix(3)
        }).sorted()
        let name = shared.randomElement(using: &random) ?? SyncNames.deviceFile
        switch Int.random(in: 0..<12, using: &random) {
        case 0, 1: return .stop(SyncStep.allCases.randomElement(using: &random) ?? .record)
        case 2: return .fullDisk(outbox: Bool.random(using: &random))
        case 3: return .fullDrive(after: Int.random(in: 0...2, using: &random))
        case 4: return .busy(name)
        case 5, 6: return .meanwhile(Int.random(in: devices.indices, using: &random), readOf: name)
        default: return .none
        }
    }

    /// Plays `count` random events and then the quiet syncs. Returns the first thing that is wrong.
    func replay(_ count: Int) async throws -> String? {
        for _ in 0..<count {
            time.withLock { $0 += 1 }
            let at = Int.random(in: devices.indices, using: &random)
            switch Int.random(in: 0..<20, using: &random) {
            case 0..<7: await edit(at, trouble(at))
            case 7..<14: await sync(at, trouble(at))
            case 14, 15: hurt(at)
            case 16:
                log.append("\(at) starts again")
                open(at)
            case 17: await readAuthors(at, trouble(at))
            case 18:
                let upload: SyncTestDrive.Upload = Bool.random(using: &random) ? .uploaded : Bool.random(using: &random) ? .uploading : .notReported
                log.append("uploads are \(upload)")
                drive.setUpload(upload)
            default:
                log.append("a day goes by")
                time.withLock { $0 += 86_400 }
            }
            for device in devices.indices {
                if let problem = try await findNewID(device) { return problem }
                keepCopies(device)
            }
        }
        return try await settle()
    }

    /// Everything works again, and the devices sync in turn until a round changes nothing, in the folder or in a library.
    /// Then it compares them.
    private func settle() async throws -> String? {
        log.append("all is quiet")
        drive.setUpload(.uploaded)
        var rounds = 0, isQuiet = false
        while !isQuiet {
            rounds += 1
            let sent = drive.copiedPaths.count, rows = devices.map(\.library.books), folders = devices.map(\.library.folders)
            var failure: String?
            for at in devices.indices {
                time.withLock { $0 += 1 }
                if let problem = await sync(at) { failure = "\(at) \(problem)" }
                if let problem = try await findNewID(at) { return problem }
            }
            isQuiet = failure == nil && drive.copiedPaths.count == sent && devices.map(\.library.books) == rows
                && devices.map(\.library.folders) == folders
            if !isQuiet, rounds == 6 { return failure ?? "still sends \(drive.copiedPaths.suffix(3))" }
        }

        // A device that joins now reads the same from the files there are.
        guard let shared = devices.first?.files.root.deletingLastPathComponent() else { return "no device is left" }
        devices.append(device(devices.count, root: shared, library: Library()))
        open(devices.count - 1)
        guard let engine = devices.last?.engine else { return "a new device does not open" }
        let read = try await engine.exchange(in: folder).read
        if !read.notArrived.isEmpty { return "a new device waits for \(read.notArrived)" }
        let first = devices[0].files.loadRegisters().entries
        for (at, device) in devices.enumerated().dropFirst() {
            let other = device.files.loadRegisters().entries
            for key in Set(first.keys).union(other.keys).sorted(by: { $0.text < $1.text }) where first[key] != other[key] {
                return "\(at) has \(describe(other[key])) and 0 has \(describe(first[key])) of \(key.text)"
            }
        }
        return wrongValue(in: first)
    }

    /// An entry in few words.
    private func describe(_ entry: SyncEntry?) -> String {
        entry.map { "\($0.value) of \($0.stamp.wall).\($0.stamp.counter) by \($0.stamp.device.prefix(4))" } ?? "nothing"
    }

    /// A value in few words.
    private func describe(_ value: JSONValue?) -> String { value.map { "\($0)" } ?? "nothing" }

    /// The first value of `entries`, or of a library, that is not the last one a person chose.
    private func wrongValue(in entries: [SyncKey: SyncEntry]) -> String? {
        for (key, made) in Dictionary(grouping: edits, by: \.key).sorted(by: { $0.key.text < $1.key.text }) {
            // An edit that another surely followed is rightly gone. Where the rules let the later ones go, earlier ones may stand.
            guard let last = made.filter({ !$0.mayBeGone }).map(\.made).max() else { continue }
            let allowed = made.filter { $0.noted >= last || $0.mayBeGone }.map(\.value)
            guard let value = entries[key]?.value, allowed.contains(value) else {
                return "\(key.text) is \(describe(entries[key])), not of \(allowed)"
            }
            if case .folder(let id, let field) = key {
                // A choice made while its device joined has no date, and takes the place of none that a folder has of its own.
                let isOld = entries[key]?.stamp.isUndated == true
                for (at, device) in devices.dropLast().enumerated() {
                    let held = option(field, of: id, in: device.library)
                    if held != value, !isOld || !allowed.contains(where: { $0 == held }) {
                        return "the folder of \(at) has \(describe(held)) and not \(value) as \(field)"
                    }
                }
                continue
            }
            if case .book(_, .keep) = key { continue }
            for (at, device) in devices.dropLast().enumerated()
            where SyncProjection.of(device.library, contents: [:]).values[key] != value {
                return "the library of \(at) lacks \(value) of \(key.text)"
            }
        }
        for id in books {
            let credits = devices.dropLast().map { device in
                device.library.books.first { $0.id == id }.map { [$0.authorNames, $0.namedDetails.narratorNames] } ?? []
            }
            if Set(credits).count != 1 { return "the authors or narrators of \(id) differ: \(credits)" }
        }
        return nil
    }
}

/// The histories, each with a seed that replays it. Only after a device took a new ID can a replay differ (`openInPlace`).
final class SyncFolderHistoryTests: XCTestCase {
    /// Plays the history of `seed` and reports what went wrong, with its last events.
    @MainActor
    private func check(seed: UInt64, count: Int = 40, withFolder: Bool = false) async throws -> Bool {
        let history = try SyncFolderHistory(seed: seed, root: try makeSandboxDirectory("sync-folder-history"), withFolder: withFolder)
        guard let problem = try await history.replay(count) else { return true }
        XCTFail("Seed \(seed): \(problem)\n\(history.log.suffix(160).joined(separator: "\n"))")
        return false
    }

    /// Whatever fails, every choice reaches every device, and nobody waits for what never comes. Each of these histories
    /// once failed: with a lost outbox file (15, 65), an old author or title sent as typed now (27, 67), a second author that
    /// only some devices named (87), older registers put back (138, 160), or narrators typed after an older device file came
    /// back (32). Play more of them, such as 1...400, after a change of the sync.
    @MainActor
    func testRandomHistories() async throws {
        for seed in [15, 27, 32, 65, 67, 87, 138, 160] as [UInt64] { guard try await check(seed: seed) else { return } }
    }

    /// The same with a folder whose listening options are chosen here and there (FU140).
    @MainActor
    func testRandomHistoriesWithAFoldersOptions() async throws {
        for seed in [1, 2, 3, 4, 5, 6] as [UInt64] { guard try await check(seed: seed, withFolder: true) else { return } }
    }
}
