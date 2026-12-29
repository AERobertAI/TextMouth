import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The merge's properties (FR43): random changes of two or three devices,
/// delivered in random orders, some twice, give one state everywhere, each
/// value its highest entry's. 300 seeded cases; the seed is in the failure.
final class SyncMergePropertyTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// How many random cases each property runs.
    private static let caseCount = 300

    /// A small world of IDs, so that random entries often meet on one key.
    private struct World {
        // Fixed IDs, so a printed seed replays its case.
        let books = (1...3).map { SyncTestFixtures.id($0) }
        let folders = (11...13).map { SyncTestFixtures.id($0) }
    }

    /// A random entry of one of `devices`, over the keys of `world`.
    private func randomEntry(_ world: World, devices: [String], using generator: inout SyncSeededGenerator) -> SyncEntry {
        let book = world.books.randomElement(using: &generator) ?? SyncTestFixtures.id(1)
        let folder = world.folders.randomElement(using: &generator) ?? SyncTestFixtures.id(11)
        let wall = Int64.random(in: 1...8, using: &generator)
        let device = devices.randomElement(using: &generator) ?? "a"
        let byHand = Int.random(in: 0..<6, using: &generator) == 0
        let bookmark = SyncTestFixtures.id(Int.random(in: 21...23, using: &generator))
        let pick = Int.random(in: 0..<11, using: &generator)
        let key: SyncKey, value: JSONValue
        switch pick {
        case 0: (key, value) = (.book(book, .presence), Bool.random(using: &generator) ? .bool(true) : .null)
        case 1, 2: (key, value) = (.book(book, .title), .string("T\(Int.random(in: 0...3, using: &generator))"))
        case 3: (key, value) = (.book(book, .rate), .integer(Int64.random(in: 100...300, using: &generator)))
        case 4: (key, value) = (.bookmark(book: book, id: bookmark), Bool.random(using: &generator) ? .null : SyncValueCoding.json(SyncBookmarkValue(Bookmark(number: 1, chapterIndex: Int.random(in: 0...3, using: &generator), characterOffset: 0))))
        case 5: (key, value) = (.folder(folder, .presence), Bool.random(using: &generator) ? .bool(true) : .null)
        case 6: (key, value) = (.folder(folder, .name), .string(["A", "a", "B"].randomElement(using: &generator) ?? "A"))
        case 7: (key, value) = (.folder(folder, .parent), Bool.random(using: &generator) ? .null : SyncValueCoding.id(world.folders.randomElement(using: &generator)))
        case 8: (key, value) = (.readingList(book: book), Bool.random(using: &generator) ? .null : .string(["A", "M", "V"].randomElement(using: &generator) ?? "V"))
        case 9:
            // A folder's own speed, or the reading list's (FR23), or that it was switched off.
            key = SyncPlaybackValues.key(of: Bool.random(using: &generator) ? .folder(folder) : .readingList, for: .speech)
            value = Bool.random(using: &generator) ? .null : .object(["speed": .integer(Int64.random(in: 100...300, using: &generator))])
        default: (key, value) = (.book(book, .folder), SyncValueCoding.id(world.folders.randomElement(using: &generator)))
        }
        return SyncEntry(key: key, value: value, stamp: SyncStamp(wall: wall, counter: 0, device: device), byHand: byHand)
    }

    /// Random entries split into batches, each batch delivered in a random order, some of them twice.
    private func deliveries(of entries: [SyncEntry], using generator: inout SyncSeededGenerator) -> [SyncEntry] {
        var delivered = entries.shuffled(using: &generator)
        for entry in entries where Int.random(in: 0..<4, using: &generator) == 0 { delivered.insert(entry, at: Int.random(in: 0...delivered.count, using: &generator)) }
        return delivered
    }

    /// Any order of delivery, with repeats, gives the same registers, and each key holds its highest entry.
    func testOrderOfDeliveryDoesNotMatter() {
        for seed in 0..<UInt64(Self.caseCount) {
            var generator = SyncSeededGenerator(seed: seed)
            let world = World()
            let entries = (0..<Int.random(in: 1...30, using: &generator)).map { _ in randomEntry(world, devices: ["a", "b", "c"], using: &generator) }
            var reference = SyncRegisters()
            reference.merge(entries)
            for _ in 0..<3 {
                var other = SyncRegisters()
                // Batches, as files arrive: each merged on its own.
                var rest = deliveries(of: entries, using: &generator)[...]
                while !rest.isEmpty {
                    let size = Int.random(in: 1...5, using: &generator)
                    other.merge(Array(rest.prefix(size)))
                    rest = rest.dropFirst(size)
                }
                XCTAssertEqual(other, reference, "seed \(seed)")
            }
            // Each key's winner is not outranked by any entry for it.
            for entry in entries {
                if let winner = reference.entries[entry.key] {
                    XCTAssertFalse(entry.outranks(winner), "seed \(seed)")
                } else {
                    XCTFail("seed \(seed): a key has no winner")
                }
            }
        }
    }

    /// Merging again changes nothing, and reports no key.
    func testMergingAgainChangesNothing() {
        for seed in 0..<UInt64(Self.caseCount) {
            var generator = SyncSeededGenerator(seed: seed)
            let world = World()
            let entries = (0..<Int.random(in: 1...30, using: &generator)).map { _ in randomEntry(world, devices: ["a", "b"], using: &generator) }
            var registers = SyncRegisters()
            registers.merge(entries)
            let before = registers
            XCTAssertTrue(registers.merge(entries).isEmpty, "seed \(seed)")
            XCTAssertEqual(registers, before, "seed \(seed)")
        }
    }

    /// Applying the registers is the same however they were delivered, applying again to the result changes nothing more, and no removal takes a change it had not seen.
    func testApplyIsSteadyAndRemovalsRespectLaterChanges() {
        for seed in 0..<UInt64(Self.caseCount) {
            var generator = SyncSeededGenerator(seed: seed)
            let world = World()
            let entries = (0..<Int.random(in: 1...30, using: &generator)).map { _ in randomEntry(world, devices: ["a", "b", "c"], using: &generator) }
            let library = Fixtures.library(books: world.books.map { Fixtures.book(id: $0) })

            var one = SyncRegisters(), two = SyncRegisters()
            one.merge(entries)
            two.merge(deliveries(of: entries, using: &generator))
            let first = SyncMerge.apply(one, to: library, voices: nil)
            let second = SyncMerge.apply(two, to: library, voices: nil)
            XCTAssertEqual(first.library, second.library, "seed \(seed)")
            XCTAssertEqual(first.booksToRemove, second.booksToRemove, "seed \(seed)")
            XCTAssertEqual(first.entriesToRecord, second.entriesToRecord, "seed \(seed)")

            // Once applied, applying again is a no-op for the books and the folders.
            let again = SyncMerge.apply(one, to: first.library, voices: nil)
            XCTAssertEqual(again.library.books, first.library.books, "seed \(seed)")
            XCTAssertEqual(again.library.folders, first.library.folders, "seed \(seed)")

            // A removed book's mark is later than every change of it that is not itself a removal.
            for id in first.booksToRemove {
                let mark = one.entries[.book(id, .presence)]
                XCTAssertEqual(mark?.value, .null, "seed \(seed)")
                for (key, entry) in one.entries where key.bookID == id && key != .book(id, .presence) {
                    if key.marksRemoval(entry.value) { continue }
                    XCTAssertLessThanOrEqual(entry.stamp, mark?.stamp ?? entry.stamp, "seed \(seed)")
                }
            }
            // Folders never exceed the depth limit or share a name under one parent.
            XCTAssertLessThanOrEqual(first.library.folders.map(\.depth).max() ?? 0, BookFolder.maxDepth, "seed \(seed)")
            let paths = first.library.folders.map { $0.fullPath.precomposedStringWithCanonicalMapping.lowercased() }
            XCTAssertEqual(Set(paths).count, paths.count, "seed \(seed)")
        }
    }
}

// MARK: - Replaying library histories

/// Devices use real local files, clocks, outboxes, projections, merge and
/// folder planning. The transport delivers chosen register snapshots between
/// launches instead of copying iCloud files. The host accepts every planned
/// row without downloading packages, and keeps the library in memory.
/// SyncTwoDeviceTests exercises file delivery and SyncLibraryHostTests
/// exercises pending index writes, folder transitions and refusal to apply.
private struct SyncHistory {
    typealias F = SyncTestFixtures

    /// Optional events are in time order. A replay can omit any subset.
    enum Event: String, CaseIterable {
        case thirdDevice, tiedAdds, removeBook, renameAndMove, quitWriting
        case loseBaseline, rebuild, quitAfterRead, quitApplying
    }

    /// Separate short histories isolate incomplete deliveries and stale
    /// package data without relying on a particular random draw.
    enum Probe: String, CaseIterable {
        case bookFirst, childFirst, foldFirst, foldAgain, stalePackage, staleTitle, futureList
    }

    /// Used only by the engine's documented interruption hook.
    enum Quit: Error { case now }

    /// A deterministic installation in this history's sandbox.
    struct Device {
        let files: SyncLocalFiles
        let identity: SyncDeviceIdentity
        var library: Library
        var engine: SyncEngine

        /// Device order and time must replay even when a seed shrinks.
        init(_ number: Int, root: URL, library: Library, time: TimeInterval) throws {
            let name = F.id(number).uuidString.lowercased()
            files = SyncLocalFiles(root: root.appendingPathComponent(name))
            identity = SyncDeviceIdentity(name: name, platform: "test", appVersion: "0.6.9", installID: name)
            try files.saveDevice(SyncDeviceState(deviceID: name, incarnation: F.id(number), installID: name, lastSeq: 0))
            self.library = library
            engine = try SyncEngine(local: files, identity: identity, now: { Date(timeIntervalSince1970: time) })
        }

        /// Reopen after a simulated quit, with the clock at the next event.
        mutating func reopen(_ time: TimeInterval) throws {
            engine = try SyncEngine(local: files, identity: identity, now: { Date(timeIntervalSince1970: time) })
        }

        /// The same winning entries a snapshot would carry: the
        /// registers' file, with the change files a quit kept out of it,
        /// which the engine puts back as it opens.
        var entries: [SyncEntry] {
            var winners = files.loadRegisters()
            if let state = files.loadDevice() {
                winners.merge(SyncOutbox(local: files, device: state).entries(after: winners.throughSeq))
            }
            return Array(winners.entries.values)
        }

        /// A quit between the outbox and baseline must survive outbox replay.
        mutating func record(quit: Bool = false) async throws {
            if quit { await engine.setStopAfter { if $0 == .outboxWrite { throw Quit.now } } }
            do {
                try await engine.record(library: library)
            } catch Quit.now {
                try reopen(401)
                try await engine.record(library: library)
            }
        }

        /// Deliver a snapshot, optionally quitting either side of the
        /// host apply. A restart always records the library it found.
        mutating func receive(
            _ entries: [SyncEntry], time: TimeInterval, quitRead: Bool = false, quitApply: Bool = false,
            edition: AudioEditPlaces.Edition? = nil
        ) async throws {
            var winners = files.loadRegisters()
            winners.merge(entries)
            var clock = files.loadClock(device: identity.installID)
            if let latest = entries.map(\.stamp).max() { clock.observe(latest, at: Date(timeIntervalSince1970: time)) }
            try files.saveRegisters(winners)
            try files.saveClock(clock)
            try reopen(time)
            if quitRead { try await record() }
            let application = await engine.application(for: library, voices: nil, audioEdition: { _ in edition })
            library = application.library
            library.books += application.booksToAdd.map(\.book)
            for id in application.booksToRemove { library.removeBook(id: id) }
            if quitApply { await engine.setStopAfter { if $0 == .apply { throw Quit.now } } }
            do {
                try await engine.didApply(application, keys: application.appliedKeys)
                try await engine.settleLaunch(library: library)
            } catch Quit.now {
                try reopen(time + 1)
            }
            try await record()
        }

        /// Rebuild the two original folders from package paths. Disk
        /// scanning is the only step replaced in index recovery.
        mutating func recover(lost: Bool, rebuilt: Bool, time: TimeInterval) async throws {
            if lost { try Data([0]).write(to: files.baselineURL) }
            if rebuilt {
                library.folders = [BookFolder(id: F.id(11), name: "One"), BookFolder(id: F.id(12), name: "Two")]
                library.readingList = ReadingList()
                if let saved = files.recordedArrangement() {
                    library = saved.restoringArrangement(of: library, readingList: true)
                }
            }
            try reopen(time)
            try await record()
        }
    }

    /// Dates in the store have whole-second precision.
    static func place(_ second: Int) -> ReadingPosition {
        var value = ReadingPosition(characterOffset: second)
        value.lastUpdated = Date(timeIntervalSince1970: TimeInterval(second))
        return value
    }

    /// The Mac edits metadata and removes a list entry or a book.
    /// The phone listens later offline. An optional third device returns
    /// weeks later. The expected state follows these choices directly.
    static func replay(_ events: [Event], root: URL) async throws -> String? {
        let one = BookFolder(id: F.id(1), name: "One"), two = BookFolder(id: F.id(2), name: "Two")
        let rows = (3...6).map { F.book(id: F.id($0), title: "A", folderPath: "One") }
        let tied = events.contains(.tiedAdds)
        let listed = (tied ? [3, 4] : [3, 4, 5]).map(F.id)
        let initial = Library(books: rows, folders: [one, two], readingList: ReadingList(bookIDs: listed))
        var mac = try Device(1, root: root, library: initial, time: 100)
        var phone = try Device(2, root: root, library: initial, time: 100)
        var away = events.contains(.thirdDevice) ? try Device(3, root: root, library: initial, time: 100) : nil
        try await mac.record()
        try await phone.record()
        try await away?.record()
        // Presence and content are separate. Without a manifest a
        // resurrected book might never be offered to the host.
        for row in rows {
            try await mac.engine.recordContent(F.content(of: row), for: row.id, joining: true)
        }
        if tied {
            mac.library.readingList.append([F.id(5)])
            phone.library.readingList.append([F.id(6)])
            try await mac.record()
            try await phone.record()
        }
        let shared = mac.entries + phone.entries
        try await mac.receive(shared, time: 400)
        try await phone.receive(shared, time: 111)
        try await away?.receive(shared, time: 112)

        // A tied key must not gain a new stamp just by being received.
        // A recipient recording later could otherwise undo the removal.
        if tied {
            for number in [5, 6] {
                let key = SyncKey.readingList(book: F.id(number))
                let received = await phone.engine.entry(for: key)
                guard let sent = shared.first(where: { $0.key == key }), received == sent else {
                    return "list entry stamped twice"
                }
            }
        }

        let victim = F.id(tied ? 5 : 4)
        let delete = events.contains(.removeBook)
        if delete { mac.library.removeBook(id: victim) }
        else { mac.library.readingList.remove([victim]) }
        let rename = events.contains(.renameAndMove)
        if rename { mac.library.folders = [BookFolder(id: one.id, name: "Renamed"), two] }
        mac.library.books = mac.library.books.map { row in
            var book = row
            if rename { book.folderPath = row.id == F.id(3) ? "Two" : "Renamed" }
            if row.id == F.id(3) {
                book.title = "Edited"
                book.author = "Writer"
                book.readingPosition = place(200)
            }
            return book
        }
        mac.library.readingList.removesFinished = true
        try await mac.record(quit: events.contains(.quitWriting))
        phone.library.books = phone.library.books.map { row in
            var book = row
            if book.id == F.id(3) { book.readingPosition = place(300) }
            return book
        }
        let lost = events.contains(.loseBaseline), rebuilt = events.contains(.rebuild)
        try await phone.recover(lost: lost, rebuilt: rebuilt, time: 500)
        try await away?.recover(lost: rebuilt, rebuilt: lost, time: 2_000_000)
        let edits = mac.entries + phone.entries
        try await phone.receive(edits, time: 2_000_010, quitRead: events.contains(.quitAfterRead),
                                quitApply: events.contains(.quitApplying))
        try await away?.receive(edits, time: 2_000_020)
        // Include every post-apply record. Two rounds expose echoes.
        for _ in 0..<2 {
            let snapshot = mac.entries + phone.entries + (away?.entries ?? [])
            try await mac.receive(snapshot, time: 2_000_030)
            try await phone.receive(snapshot, time: 2_000_040)
            try await away?.receive(snapshot, time: 2_000_050)
        }
        let expected = Set(rows.map(\.id)).subtracting(delete ? [victim] : [])
        let order = (tied ? [3, 4, 6] : [3, 5]).map(F.id)
        for library in [mac.library, phone.library, away?.library].compactMap({ $0 }) {
            if Set(library.books.map(\.id)) != expected || library.books.count != expected.count { return "book IDs" }
            if library.readingList.bookIDs != order || !library.readingList.removesFinished { return "list or options" }
            if Set(library.folders.map(\.id)) != [one.id, two.id] || library.folders.count != 2 { return "folder IDs" }
            if !library.folders.contains(where: { $0.id == one.id && $0.name == (rename ? "Renamed" : "One") }) {
                return "folder name"
            }
            let book = library.books.first { $0.id == F.id(3) }
            if book?.readingPosition?.characterOffset != 300 { return "offline place" }
            if book?.title != "Edited" || book?.author != "Writer" { return "metadata" }
            if book?.folderPath != (rename ? "Two" : "One") { return "book move" }
        }
        return nil
    }

    /// One decisive event per short history, with a deterministic choice
    /// of case, partial folder presence and checkpoint age.
    static func probe(_ event: Probe, seed: UInt64, root: URL) async throws -> String? {
        var random = SyncSeededGenerator(seed: seed)
        let variant = random.next().isMultiple(of: 2)
        let shelf = BookFolder(id: F.id(10), name: "News")
        let other = F.id(11), child = F.id(12)
        var row = F.book(id: F.id(20), title: "A", folderPath: shelf.name)
        var library = Library(books: [row], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [row.id])
        let presence = F.entry(.folder(other, .presence), .bool(true), wall: 0, device: "0")
        let name = F.entry(.folder(other, .name), .string(variant ? "NEWS" : "News"), wall: 0, device: "0")
        switch event {
        case .bookFirst:
            var device = try Device(3, root: root, library: Library(), time: 100)
            try await device.record()
            let moved = F.entry(.book(row.id, .folder), SyncValueCoding.id(other), wall: 10)
            try await device.receive(F.presence(of: row, wall: 10) + [moved] + (variant ? [presence] : []), time: 110)
            // The book is in view at once, at the top level, and goes
            // to its folder when that arrives. Had this device sent the
            // top level as a move of its own, the book would stay there.
            let inView = device.library.books.map(\.folderPath) == [""]
            try await device.receive([name, presence], time: 120)
            return inView && device.library.books.first?.folderPath == name.value.stringValue ? nil : "hidden or misplaced book"
        case .childFirst:
            var device = try Device(3, root: root, library: library, time: 100)
            try await device.record()
            let branch = [
                F.entry(.folder(child, .presence), .bool(true), wall: 5),
                F.entry(.folder(child, .name), .string("news"), wall: 5),
                F.entry(.folder(child, .parent), SyncValueCoding.id(other), wall: 5),
            ]
            try await device.receive(branch + (variant ? [presence] : []), time: 110)
            guard device.library.folders == [shelf] else { return "false fold" }
            let parent = F.entry(.folder(other, .name), .string("Archive"), wall: 1)
            try await device.receive([presence, parent], time: 120)
            return device.library.folders.contains { $0.fullPath == "Archive/news" } ? nil : "child path"
        case .foldFirst, .foldAgain:
            library.folders.append(BookFolder(id: child, name: "Talks", parentPath: shelf.name))
            var device = try Device(3, root: root, library: library, time: 100)
            try await device.record()
            if event == .foldFirst {
                let fold = F.entry(.folder(shelf.id, .presence), SyncValueCoding.id(other), wall: 5)
                try await device.receive([fold] + (variant ? [presence] : []), time: 110)
                if device.library.folders != library.folders { return "lost waiting folder" }
            }
            try await device.receive([presence, name], time: 120)
            let parent = await device.engine.entry(for: .folder(child, .parent))
            let folder = await device.engine.entry(for: .book(row.id, .folder))
            return parent?.stamp.wall == 0 && folder?.stamp.wall == 0 ? nil : "automatic move published"
        case .stalePackage, .staleTitle, .futureList:
            row.readingPosition = place(200)
            var mark = Bookmark(id: F.id(21), number: 1, chapterIndex: 0, characterOffset: 5)
            mark.dateCreated = Date(timeIntervalSince1970: 190)
            row.bookmarks = [mark]
            library.books = [row]
            var device = try Device(3, root: root, library: library, time: 300)
            try await device.record()
            if event == .stalePackage {
                row.readingPosition = variant ? nil : place(100)
                row.bookmarks = []
                device.library.books = [row]
            } else if event == .staleTitle {
                row.title = "Z"
                device.library.books = [row]
                try Data([0]).write(to: device.files.baselineURL)
            } else {
                let data = Data(#"{"bookIDs":[{"future":true}]}"#.utf8)
                device.library.readingList = try JSONDecoder().decode(ReadingList.self, from: data)
            }
            try device.reopen(400)
            try await device.record()
            try await device.receive([], time: 500)
            let saved = device.library.books.first
            if saved?.readingPosition?.characterOffset != 200 || saved?.bookmarks.first?.id != mark.id { return "older package" }
            if saved?.title != "A" { return "stale title" }
            let order = await device.engine.entry(for: .readingList(book: row.id))
            return order?.value.stringValue == nil ? "false list removal" : nil
        }
    }

    /// One random change such as a listener makes, or none where the library refuses it. `step` gives a new folder its ID,
    /// so that a seed replays.
    static func change(_ library: inout Library, step: Int, using random: inout SyncSeededGenerator) {
        let book = F.id(Int.random(in: 1...6, using: &random)), folder = library.folders.randomElement(using: &random)
        let name = ["A", "B", "C", "a"].randomElement(using: &random) ?? "A", isOn = Bool.random(using: &random)
        let path = isOn ? library.folders.randomElement(using: &random)?.fullPath ?? "" : ""
        let scope = isOn ? PlaybackScope(audio: PlaybackChoices(speed: Double(Int.random(in: 4...12, using: &random)) / 4)) : nil
        switch Int.random(in: 0..<13, using: &random) {
        case 0, 1:
            guard let made = library.createFolder(name: name, parentPath: path) else { return }
            library.folders = library.folders.map { $0.id == made.id ? made.withID(F.id(100 + step)) : $0 }
        case 2: if let folder { library.renameFolder(id: folder.id, to: name) }
        case 3: if let folder { library.moveFolder(id: folder.id, toParentPath: path) }
        case 4: if let folder { library.removeFolder(id: folder.id) }
        case 5:
            library.folders = library.folders.map { row in
                var row = row
                if row.id == folder?.id { row.playbackScope = scope }
                return row
            }
        case 6, 7: library.edit(book) { $0.folderPath = path }
        case 8: library.removeBook(id: book)
        case 9: if library.books.contains(where: { $0.id == book }) { library.readingList.append([book]) }
        case 10: library.readingList.remove([book])
        case 11: library.readingList.move(book, isOn ? .up : .down)
        default:
            library.readingList.removesFinished = isOn
            library.readingList.playbackScope = scope
        }
    }

    /// Two devices change folders, books and the Reading List, take what the other has, sometimes only a part of it, and
    /// start again, in a random order. At some starts one finds a library.json of any earlier moment (B120), whose books are
    /// read from their packages. That must change nothing in the library as it was, and send nothing. In the end both
    /// devices have one library. Returns what went wrong first.
    static func puttingBack(seed: UInt64, root: URL) async throws -> String? {
        var random = SyncSeededGenerator(seed: seed)
        let rows = (1...6).map { F.book(id: F.id($0)) }
        let start = Library(books: rows, folders: [BookFolder(id: F.id(11), name: "A")], readingList: ReadingList(bookIDs: rows.map(\.id)))
        var devices = try [1, 2].map { try Device($0, root: root, library: start, time: 100) }
        for device in devices { try await device.engine.record(library: device.library) }
        for row in rows { try await devices[0].engine.recordContent(F.content(of: row), for: row.id, joining: true) }
        var earlier = [[start], [start]]
        /// The keys of what syncs whose values are not the same in both libraries.
        func differences(_ library: Library, _ other: Library) -> [String] {
            let one = SyncProjection.of(library, contents: [:]).values, two = SyncProjection.of(other, contents: [:]).values
            return Set(one.keys).union(two.keys).filter { one[$0] != two[$0] }.map(\.text).sorted()
        }

        for step in 1...40 {
            let at = Int.random(in: 0...1, using: &random), time = TimeInterval(100 + step)
            switch Int.random(in: 0..<8, using: &random) {
            case 0..<5:
                change(&devices[at].library, step: step, using: &random)
                try await devices[at].record()
            case 5, 6:
                let isWhole = Bool.random(using: &random)
                let sent = devices[1 - at].entries.sorted { $0.key.text < $1.key.text }
                try await devices[at].receive(sent.filter { _ in isWhole || Bool.random(using: &random) }, time: time)
            default:
                guard var copy = earlier[at].randomElement(using: &random), let record = devices[at].files.recordedArrangement() else { continue }
                copy.books = devices[at].library.books
                let restored = record.restoringArrangement(ofOlder: copy), changes = differences(devices[at].library, restored)
                if !changes.isEmpty { return "step \(step) changed \(changes)" }
                devices[at].library = restored
                try devices[at].reopen(time)
                let sent = try await devices[at].engine.record(library: restored).recorded
                if sent > 0 { return "step \(step) sent \(sent)" }
            }
            earlier[at].append(devices[at].library)
        }
        for round in 1...3 {
            for at in 0...1 { try await devices[at].receive(devices[1 - at].entries, time: TimeInterval(1_000 * round + at)) }
        }
        let apart = differences(devices[0].library, devices[1].library)
        return apart.isEmpty ? nil : "the devices differ in \(apart)"
    }

    /// Pick independent optional events. Include a complete schedule to
    /// cover the conjunction of every cut even in a short run.
    static func events(seed: UInt64) -> [Event] {
        var random = SyncSeededGenerator(seed: seed)
        return Event.allCases.filter { _ in seed == 98111 || random.next().isMultiple(of: 2) }
    }
}

extension SyncMergePropertyTests {
    /// Compare thrown errors by domain and code. An error description
    /// can include the sandbox's random path and prevent shrinking.
    private func failure(in events: [SyncHistory.Event]) async -> String? {
        do {
            let root = try makeSandboxDirectory("sync-history")
            return try await SyncHistory.replay(events, root: root)
        } catch {
            let problem = error as NSError
            return "\(problem.domain) \(problem.code)"
        }
    }

    /// Search all shorter ordered subsequences by increasing length.
    /// There are at most nine switches. No shrinking runs on a pass.
    private func shortest(_ events: [SyncHistory.Event], showing problem: String) async -> [SyncHistory.Event] {
        let masks = 0..<(1 << events.count)
        for count in 0..<events.count {
            for mask in masks where mask.nonzeroBitCount == count {
                let candidate = events.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element }
                if await failure(in: candidate) == problem { return candidate }
            }
        }
        return events
    }

    /// Seed, complete schedule and shortest reproduction are sufficient
    /// to rerun a failure without any files from the failing machine.
    func testLibraryRecoveryHistories() async throws {
        for seed in UInt64(98111)..<98143 {
            let events = SyncHistory.events(seed: seed)
            if let problem = await failure(in: events) {
                let minimal = await shortest(events, showing: problem)
                return XCTFail("Seed \(seed) \(problem), shortest \(minimal.map(\.rawValue)), original \(events.map(\.rawValue))")
            }
        }
    }

    /// An older library.json put back at any moment of any history changes nothing that syncs (B120).
    func testAnOlderIndexInAnyHistory() async throws {
        for seed in UInt64(1)...12 {
            let root = try makeSandboxDirectory("sync-older-index-\(seed)")
            if let problem = try await SyncHistory.puttingBack(seed: seed, root: root) { return XCTFail("Seed \(seed): \(problem)") }
        }
    }

    /// Vary delivery order, a third writer and the cut after the outbox
    /// write. Only the removed ID may disappear. A later edit of its
    /// neighbour and a deliberate move must survive on every device.
    func testRemovalHistories() async throws {
        for schedule in 0..<8 {
            let root = try makeSandboxDirectory("sync-removal-\(schedule)")
            let shelf = BookFolder(name: "May"), other = BookFolder(name: "June")
            let gone = SyncTestFixtures.book(folderPath: shelf.fullPath)
            let kept = SyncTestFixtures.book(folderPath: shelf.fullPath)
            let initial = Library(books: [gone, kept], folders: [shelf, other])
            var mac = try SyncHistory.Device(1, root: root, library: initial, time: 100)
            var phone = try SyncHistory.Device(2, root: root, library: Library(), time: 100)
            var third = schedule & 1 == 0 ? nil : try SyncHistory.Device(3, root: root, library: Library(), time: 100)
            try await mac.record()
            for row in initial.books {
                try await mac.engine.recordContent(SyncTestFixtures.content(of: row), for: row.id)
            }
            try await phone.receive(mac.entries, time: 200)
            try await third?.receive(mac.entries, time: 200)
            let scan = await phone.engine.beginBackup()
            try mac.files.removing(gone.id, at: Date(timeIntervalSince1970: 300)) {}
            mac.library.removeBook(id: gone.id)
            try mac.reopen(400)
            if schedule & 2 != 0 {
                await mac.engine.setStopAfter { if $0 == .outboxWrite { throw SyncHistory.Quit.now } }
            }
            do {
                try await mac.engine.record(library: mac.library, removalIDs: mac.files.removalIDs())
            } catch SyncHistory.Quit.now {
                try mac.reopen(401)
                try await mac.engine.record(library: mac.library, removalIDs: mac.files.removalIDs())
            }
            try phone.reopen(500)
            try await phone.record()
            try phone.library.removeFolderThrowing(id: shelf.id)
            phone.library.edit(kept.id) { $0.folderPath = other.fullPath }
            try await phone.record()
            let changed = SyncTestFixtures.content(of: gone, manifest: "m2")
            let sent = try await phone.engine.recordContent(changed, for: gone.id, replacing: "m1", scanned: scan)
            XCTAssertTrue(sent, "schedule \(schedule)")
            mac.library.edit(kept.id) { $0.title = "Corrected" }
            try await mac.record()
            try await third?.receive(schedule & 4 == 0 ? phone.entries : mac.entries, time: 550)
            for _ in 0..<2 {
                let first = schedule & 4 == 0 ? phone.entries + mac.entries : mac.entries + phone.entries
                let entries = first + (third?.entries ?? [])
                try await mac.receive(entries, time: 600)
                try await phone.receive(entries, time: 600)
                try await third?.receive(entries, time: 600)
            }
            for library in [mac.library, phone.library, third?.library].compactMap({ $0 }) {
                XCTAssertEqual(library.books.map(\.id), [kept.id], "schedule \(schedule)")
                XCTAssertEqual(library.books.first?.folderPath, other.fullPath, "schedule \(schedule)")
                XCTAssertEqual(library.books.first?.title, "Corrected", "schedule \(schedule)")
            }
        }
    }

    /// The Mac's clock is ten days ahead, which the iPhone's doesn't follow. What the iPhone makes of a book's file that
    /// the Mac recorded stands on both, and so does its removal of a book the Mac added, whose newer file it hasn't got yet.
    func testAFileAndARemovalStandAfterADeviceWhoseClockIsFarAhead() async throws {
        let root = try makeSandboxDirectory("sync-clock-far-ahead"), day: TimeInterval = 24 * 60 * 60
        let changed = SyncTestFixtures.book(), gone = SyncTestFixtures.book()
        var mac = try SyncHistory.Device(1, root: root, library: Library(books: [changed, gone]), time: 11 * day)
        var phone = try SyncHistory.Device(2, root: root, library: Library(), time: day)
        try await mac.record()
        for row in [changed, gone] { try await mac.engine.recordContent(SyncTestFixtures.content(of: row), for: row.id) }
        try await phone.receive(mac.entries, time: day)
        try await mac.engine.recordContent(SyncTestFixtures.content(of: gone, manifest: "m2"), for: gone.id)
        try await phone.receive(mac.entries, time: day)

        let scan = await phone.engine.beginBackup()
        let content = SyncTestFixtures.content(of: changed, manifest: "m2")
        let sent = try await phone.engine.recordContent(content, for: changed.id, replacing: "m1", scanned: scan)
        XCTAssertTrue(sent)
        try phone.files.removing(gone.id, at: Date(timeIntervalSince1970: day)) {}
        phone.library.removeBook(id: gone.id)
        try await phone.engine.record(library: phone.library, removalIDs: phone.files.removalIDs())
        // Each device merges what the other has, the Mac first.
        try await mac.receive(phone.entries, time: 11 * day)
        try await phone.receive(mac.entries, time: day)

        for device in [mac, phone] {
            let winner = await device.engine.entry(for: .book(changed.id, .content))
            XCTAssertEqual(winner?.value["manifest"], .string("m2"), "the older file came back")
            XCTAssertEqual(device.library.books.map(\.id), [changed.id], "the removed book came back")
        }
    }

    /// The Mac's clock is too far ahead for the iPhone's to follow. What a person takes away on the iPhone, a day and a
    /// half after the Mac made it, stays away on both: a book, also when TextMouth quits before it is sent; six of seven
    /// books, once Sync Now confirms them; a folder; a feed; and Keep on All Devices.
    func testWhatIsTakenAwayStaysAwayAfterADeviceWhoseClockIsAhead() async throws {
        let root = try makeSandboxDirectory("sync-removal-clock-ahead"), day: TimeInterval = 24 * 60 * 60, removal = 2.5 * day
        // Two days ahead, the Mac's stamps are less than a day past the removal.
        for ahead in [10 * day, 2 * day] {
            for (quits, count) in [(false, 1), (true, 1), (false, 6), (true, 6)] {
                let label = "\(ahead / day) days, \(count) books\(quits ? ", TextMouth quits" : "")"
                let folder = root.appendingPathComponent(label), gone = (0..<count).map { _ in SyncTestFixtures.book() }, kept = SyncTestFixtures.book()
                let shelf = BookFolder(id: UUID(), name: "Shelf")
                let feed = Feed(feedURL: URL(fileURLWithPath: "/feed.xml"), folderID: UUID(), subscribedDate: Date(timeIntervalSince1970: 1_000))
                let library = SyncTestFixtures.library(books: gone + [kept], folders: [shelf])
                var mac = try SyncHistory.Device(1, root: folder, library: library, time: ahead + day)
                var phone = try SyncHistory.Device(2, root: folder, library: Library(), time: day)
                try await mac.engine.record(library: mac.library, feeds: [feed])
                for row in library.books { try await mac.engine.recordContent(SyncTestFixtures.content(of: row), for: row.id) }
                // The name is a later word on the folder than that it is there.
                mac.library.folders[0].name = "Old Shelf"
                try await mac.engine.record(library: mac.library, feeds: [feed])
                try await mac.engine.recordKeep(true, for: [kept.id])
                try await phone.receive(mac.entries, time: day)
                XCTAssertEqual(phone.library.folders.map(\.name), ["Old Shelf"], label)

                try phone.reopen(removal)
                try await phone.engine.record(library: phone.library, feeds: [feed], removalIDs: [])
                try await phone.engine.settleLaunch(library: phone.library, feeds: [feed])
                // A folder missing at the launch is put back (R7), so it is deleted before the quit.
                try phone.library.removeFolderThrowing(id: shelf.id)
                try await phone.engine.record(library: phone.library, feeds: [], removalIDs: [])
                try await phone.engine.recordKeep(false, for: [kept.id])
                for book in gone {
                    try phone.files.removing(book.id, at: Date(timeIntervalSince1970: removal)) {}
                    phone.library.removeBook(id: book.id)
                }
                if quits { try phone.reopen(removal + 1) }
                let result = try await phone.engine.record(library: phone.library, feeds: [], removalIDs: phone.files.removalIDs())
                XCTAssertEqual(result.heldRemovals, count > 1 ? count : 0, label)
                try await phone.engine.record(
                    library: phone.library, feeds: [], removalIDs: phone.files.removalIDs(), confirming: result.heldKeys
                )

                try await mac.receive(phone.entries, time: ahead + removal)
                try await phone.receive(mac.entries, time: removal + 2)
                for device in [mac, phone] {
                    XCTAssertEqual(device.library.books.map(\.id), [kept.id], "\(label): a removed book came back")
                    XCTAssertEqual(device.library.folders, [], "\(label): the folder came back")
                    let ofFeed = device.entries.filter { $0.key.feedID == feed.id }.max { $0.stamp < $1.stamp }
                    XCTAssertEqual(ofFeed?.key, .feed(feed.id, .presence), "\(label): the feed came back")
                    XCTAssertEqual(ofFeed?.value, .null, label)
                    let keptEverywhere = await device.engine.keptBookIDs()
                    XCTAssertEqual(keptEverywhere, [], "\(label): the book is kept again")
                }
            }
        }
    }

    /// Each probe is already a single event, so it needs no shrinking.
    func testPartialDeliveryAndRecoveryHistories() async throws {
        for seed in UInt64(98111)..<98115 {
            for event in SyncHistory.Probe.allCases {
                do {
                    let root = try makeSandboxDirectory("sync-probe")
                    if let failure = try await SyncHistory.probe(event, seed: seed, root: root) {
                        return XCTFail("Seed \(seed) \(event.rawValue) failed with \(failure)")
                    }
                } catch {
                    return XCTFail("Seed \(seed) \(event.rawValue) threw \(error)")
                }
            }
        }
    }
}

// MARK: - A book's text read again

/// Devices that share a book, each with its own version of the book's text, which it reads again in its own time (B197).
/// The entries travel as in `SyncHistory`, and the place and the skipped headings move as the app moves them
/// (`PlaceRelocator`).
private struct RereadHistory {
    typealias F = SyncTestFixtures

    /// The time of the first event, in seconds.
    static let start: TimeInterval = 1_000

    /// The text at first; with a sentence put in; with a chapter put in before the others; and with two chapters joined.
    static let versions: [[String]] = [
        MillBook.chapters,
        [MillBook.millrace.replacingOccurrences(of: "By noon", with: "It had rained all February. By noon")] + MillBook.chapters.dropFirst(),
        [MillBook.granary] + MillBook.chapters,
        [MillBook.millrace + "\n\n" + MillBook.wheel, MillBook.stones, MillBook.flour],
    ]
    /// Words that every version holds once: where the listener stops.
    static let phrases = ["spirit level", "hand-painted sign", "French burrs", "upturned crate"]
    /// The chapters whose headings the listener skips. The third version has the last one's alone, and the fourth no
    /// heading for the second one.
    static let chapters = ["CHAPTER I.", "CHAPTER II.", "CHAPTER III.", "CHAPTER V."]
    static let bookID = F.id(3)

    /// A device, and the version of the text it holds.
    struct Reader {
        var device: SyncHistory.Device
        var texts = RereadHistory.versions[0]
        /// Whether it runs TextMouth 0.6.10, which dates a place when its text moves it, and takes a place's other
        /// numbers for another place.
        let isOld: Bool

        /// The book's place on this device.
        var place: ReadingPosition? { device.library.books.first?.readingPosition }

        /// Takes the places of the book where `relocation` moves them, at `time`.
        mutating func move(at time: TimeInterval, by relocation: (PlaceRelocator.Places) -> PlaceRelocator.Outcome?) {
            guard let original = device.library.books.first?.relocatablePlaces, var moved = relocation(original)?.places else { return }
            if isOld, moved.position?.numbers != original.position?.numbers {
                moved.position?.lastUpdated = Date(timeIntervalSince1970: time)
            }
            device.library.edit(RereadHistory.bookID) { $0.takeMovedPlaces(original: original, moved: moved) }
        }
    }

    /// Where the book stands on one device: the words at its place there, the place's date, the labels of the headings it
    /// skips, those included that its text lacks, and the sync's entries of both.
    struct Standing: Equatable {
        var phrase: String?
        var date: Date?
        var skips: Set<String> = []
        var entries: [SyncEntry] = []
    }

    private var readers: [Reader]
    /// Each event moves the time on by some seconds.
    private var time = RereadHistory.start
    /// Where the listener stopped last, the date of the place saved there, and what the last choice of a heading left
    /// skipped on its device.
    private(set) var latest = Standing()

    /// `count` devices that hold the first version, the one at `old` on 0.6.10. With `wordless`, an older TextMouth left
    /// a place without words on all of them.
    init(count: Int, old: Int? = nil, wordless: Bool = false, root: URL) throws {
        var book = F.book(id: Self.bookID, title: "The Mill")
        if wordless {
            latest.phrase = Self.phrases[0]
            try Self.read(&book, to: Self.phrases[0], in: Self.versions[0], at: Self.start)
            book.readingPosition?.anchor = nil
        }
        let library = F.library(books: [book])
        readers = try (0..<count).map { index in
            Reader(device: try SyncHistory.Device(index + 1, root: root, library: library, time: Self.start), isOld: index == old)
        }
    }

    /// Where `phrase` stands in `texts`, a version of the text.
    private static func place(of phrase: String, in texts: [String]) throws -> TextPlace {
        let chapter = try XCTUnwrap(texts.firstIndex { $0.contains(phrase) }, "no \(phrase)")
        return try Phrase.place(of: phrase, inChapter: chapter, of: texts)
    }

    /// Gives `book` the place at `phrase` in `texts`, saved at `time`.
    private static func read(_ book: inout Book, to phrase: String, in texts: [String], at time: TimeInterval) throws {
        let place = try Self.place(of: phrase, in: texts)
        var position = ReadingPosition(
            chapterIndex: place.chapter, characterOffset: place.offset, anchor: try SavedPlace.anchor(at: place, in: texts)
        )
        position.lastUpdated = Date(timeIntervalSince1970: time)
        book.readingPosition = position
    }

    /// The listener reads on the device `index` until `phrase`, `seconds` after the last event.
    mutating func read(on index: Int, to phrase: String, after seconds: Int = 60) throws {
        time += TimeInterval(seconds)
        var book = try XCTUnwrap(readers[index].device.library.books.first)
        try Self.read(&book, to: phrase, in: readers[index].texts, at: time)
        readers[index].device.library.books = [book]
        latest.phrase = phrase
        latest.date = book.readingPosition?.lastUpdated
    }

    /// The listener skips the heading of the chapter that begins with `chapter` on the device `index`, or no longer skips
    /// it. The app's sync, on already, records the choice at once. Nothing happens where the device's text lacks the
    /// heading.
    mutating func toggleSkip(on index: Int, of chapter: String, after seconds: Int = 60) async throws {
        time += TimeInterval(seconds)
        var reader = readers[index]
        guard let heading = MillBook.headings(of: reader.texts).first(where: { $0.text.hasPrefix(chapter) }),
              var book = reader.device.library.books.first else { return }
        var skipped = book.skippedHeadings ?? []
        if skipped.contains(where: { $0.id == heading.id }) {
            skipped.removeAll { $0.id == heading.id }
        } else {
            skipped.append(try SavedPlace.skip(of: heading, in: reader.texts))
        }
        book.setSkippedHeadings(skipped)
        try reader.device.reopen(time)
        try await reader.device.record()
        reader.device.library.books = [book]
        try await reader.device.record()
        readers[index] = reader
        latest.skips = Self.skips(of: reader)
    }

    /// The labels of the headings that `reader`'s book skips, or would if its text had them.
    private static func skips(of reader: Reader) -> Set<String> {
        let book = reader.device.library.books.first
        return Set(((book?.skippedHeadings ?? []) + (book?.waitingSkippedHeadings ?? [])).map(\.label))
    }

    /// Whether every heading that a device skips is one of its text.
    var skipsAreInTheTexts: Bool {
        readers.allSatisfy { reader in
            Set(reader.device.library.books.first?.skippedHeadingIDs ?? []).isSubset(of: MillBook.headings(of: reader.texts).map(\.id))
        }
    }

    /// The labels of the headings that the device `index` would skip, and whose skips wait, since its text lacks them.
    func waitingSkips(on index: Int) -> [String] {
        (readers[index].device.library.books.first?.waitingSkippedHeadings ?? []).map(\.label)
    }

    /// The device `index` reads the book's text again, as `version`: a rebuild, which has the text it replaces.
    mutating func readAgain(on index: Int, as version: [String], after seconds: Int = 60) {
        time += TimeInterval(seconds)
        let old = MillBook.loaded(readers[index].texts), new = MillBook.loaded(version)
        readers[index].texts = version
        readers[index].move(at: time) { PlaceRelocator.relocate($0, from: { old }, to: new) }
    }

    /// The device `index` records, takes what the devices `others` sent (all of them, when nil), and opens the book,
    /// whose place then goes to its words.
    mutating func sync(_ index: Int, with others: [Int]? = nil, after seconds: Int = 60) async throws {
        time += TimeInterval(seconds)
        let sent = readers.indices.filter { $0 != index && others?.contains($0) != false }.flatMap { readers[$0].device.entries }
        var reader = readers[index]
        try reader.device.reopen(time)
        try await reader.device.record()
        try await reader.device.receive(sent, time: time)
        if reader.isOld, let winner = Self.entries(of: reader).first(where: { $0.key == .book(Self.bookID, .position) }),
           let taken = SyncValueCoding.decode(ReadingPosition.self, from: winner.value), taken.numbers != reader.place?.numbers {
            reader.device.library.edit(Self.bookID) { $0.readingPosition = taken }
        }
        let content = MillBook.loaded(reader.texts)
        reader.move(at: time) { PlaceRelocator.relocate($0, within: content) }
        readers[index] = reader
    }

    /// The sync's entries of the place and of the skipped headings, as `reader` has them.
    private static func entries(of reader: Reader) -> [SyncEntry] {
        [.book(bookID, .position), .book(bookID, .skippedHeadings)].compactMap { key in reader.device.entries.first { $0.key == key } }
    }

    /// Where the book stands on each device.
    var standings: [Standing] {
        readers.map { reader in
            let phrase = reader.place.flatMap { place in
                Self.phrases.first { (try? Self.place(of: $0, in: reader.texts)) == place.numbers }
            }
            return Standing(
                phrase: phrase, date: reader.place?.lastUpdated, skips: Self.skips(of: reader), entries: Self.entries(of: reader)
            )
        }
    }

    /// Replays a random history of `count` devices, the one at `old` on 0.6.10. Then every device syncs with all the
    /// others `rounds` times, by when nothing may be left to send. Returns what is wrong, or nil.
    static func replay(seed: UInt64, count: Int, old: Int? = nil, rounds: Int, root: URL) async throws -> String? {
        var random = SyncSeededGenerator(seed: seed)
        var history = try RereadHistory(count: count, old: old, wordless: seed.isMultiple(of: 2), root: root)
        for _ in 0..<10 {
            let index = Int.random(in: 0..<count, using: &random)
            let seconds = Int.random(in: 2...50, using: &random)
            switch Int.random(in: 0..<4, using: &random) {
            case 0: try history.read(on: index, to: phrases.randomElement(using: &random) ?? phrases[0], after: seconds)
            case 1: history.readAgain(on: index, as: versions.randomElement(using: &random) ?? versions[0], after: seconds)
            case 2: try await history.toggleSkip(on: index, of: chapters.randomElement(using: &random) ?? chapters[0], after: seconds)
            default: try await history.sync(index, with: (0..<count).filter { _ in Bool.random(using: &random) }, after: seconds)
            }
        }
        var settled: [Standing] = []
        for _ in 0...rounds {
            settled = history.standings
            for index in (0..<count).shuffled(using: &random) { try await history.sync(index) }
        }
        let standings = history.standings, latest = history.latest
        if standings != settled { return "a place or a skip goes back and forth" }
        if standings.contains(where: { $0 != standings.first }) { return "the devices differ" }
        if !history.skipsAreInTheTexts { return "a skip is off its heading" }
        if old == nil, standings.first?.skips != latest.skips { return "the latest choice of a heading is lost" }
        guard let standing = standings.first, standing.date != nil else { return nil }
        if standing.phrase == nil { return "a place is off its words" }
        if old != nil { return nil }
        let isLatest = standing.phrase == latest.phrase && (latest.date == nil || standing.date == latest.date)
        return isLatest ? nil : "the latest reading is lost"
    }
}

private extension ReadingPosition {
    /// The place's numbers: its chapter, and the offset in the chapter's text.
    var numbers: TextPlace { TextPlace(chapter: chapterIndex, offset: characterOffset) }
}

extension SyncMergePropertyTests {
    /// An update reads the book again on the first device, while the second, which was read on offline, still has the
    /// text of before. The later reading stands on both, whichever syncs first. When the update comes to the second
    /// device too, nobody has read on, so it has nothing to send.
    func testATextReadAgainNeverUndoesLaterReading() async throws {
        for first in 0...1 {
            var history = try RereadHistory(count: 2, root: try makeSandboxDirectory("sync-reread-\(first)"))
            try history.read(on: 0, to: "spirit level")
            for index in [0, 1] { try await history.sync(index) }
            try history.read(on: 1, to: "French burrs")
            history.readAgain(on: 0, as: RereadHistory.versions[2])
            for index in [first, 1 - first, first] { try await history.sync(index) }
            let standings = history.standings
            XCTAssertEqual(standings.map(\.phrase), ["French burrs", "French burrs"], "device \(first) first")
            XCTAssertEqual(standings.map(\.date), [history.latest.date, history.latest.date], "device \(first) first")

            history.readAgain(on: 1, as: RereadHistory.versions[3])
            for index in [1, 0, 1] { try await history.sync(index) }
            XCTAssertEqual(history.standings, standings, "device \(first) first")
        }
    }

    /// The same with the headings that a book skips (B211). The first device reads the book again, while the listener
    /// skips one more heading on the second, and no longer skips another. The choices stand on both, whichever syncs
    /// first, and are sent once.
    func testATextReadAgainNeverUndoesALaterSkip() async throws {
        for first in 0...1 {
            for version in RereadHistory.versions.indices.dropFirst() {
                let what = "device \(first) first, version \(version)"
                var history = try RereadHistory(count: 2, root: try makeSandboxDirectory("sync-skips-\(first)-\(version)"))
                try await history.toggleSkip(on: 0, of: "CHAPTER I.")
                try await history.toggleSkip(on: 0, of: "CHAPTER II.")
                for index in [0, 1] { try await history.sync(index) }
                try await history.toggleSkip(on: 1, of: "CHAPTER III.")
                try await history.toggleSkip(on: 1, of: "CHAPTER I.")
                history.readAgain(on: 0, as: RereadHistory.versions[version])
                for index in [first, 1 - first, first] { try await history.sync(index) }
                let standings = history.standings
                for standing in standings {
                    XCTAssertEqual(standing.skips, ["CHAPTER II. The Wheel", "CHAPTER III. The Stones"], what)
                }
                XCTAssertTrue(history.skipsAreInTheTexts, what)
                for index in [first, 1 - first] { try await history.sync(index) }
                XCTAssertEqual(history.standings, standings, what)
            }
        }
    }

    /// A heading that one device's text lacks waits there, and is still skipped on a device whose text has it, wherever it
    /// stands in that text (B211).
    func testASkipThatWaitsOnOneDeviceIsMadeOnAnother() async throws {
        var history = try RereadHistory(count: 2, root: try makeSandboxDirectory("sync-skips-waiting"))
        try await history.toggleSkip(on: 0, of: "CHAPTER II.")
        history.readAgain(on: 0, as: RereadHistory.versions[3])
        history.readAgain(on: 1, as: RereadHistory.versions[2])
        // The choice made last goes out with the one that waits.
        try await history.toggleSkip(on: 0, of: "CHAPTER III.")
        XCTAssertEqual(history.waitingSkips(on: 0), ["CHAPTER II. The Wheel"])
        for index in [0, 1, 0, 1] { try await history.sync(index) }
        XCTAssertEqual(history.waitingSkips(on: 1), [])
        XCTAssertEqual(history.waitingSkips(on: 0), ["CHAPTER II. The Wheel"])
        for standing in history.standings { XCTAssertEqual(standing.skips, ["CHAPTER II. The Wheel", "CHAPTER III. The Stones"]) }
        XCTAssertTrue(history.skipsAreInTheTexts)
    }

    /// Two or three devices read the text again, are read on, and skip headings in any order. The latest reading stands
    /// at its words on all of them after two rounds of syncs, and so does the latest choice of the skipped headings. No
    /// device answers another's numbers with its own.
    func testRereadHistories() async throws {
        for seed in UInt64(98111)..<98123 {
            for count in 2...3 {
                let root = try makeSandboxDirectory("sync-reread")
                if let problem = try await RereadHistory.replay(seed: seed, count: count, rounds: 2, root: root) {
                    XCTFail("Seed \(seed), \(count) devices: \(problem)")
                }
            }
        }
    }

    /// The same with one device on 0.6.10, which dates its own moves, so that an earlier place of its own can win. The
    /// others answer none of them: all come to one place, at its words, and stay there.
    func testRereadHistoriesWithAnOlderVersion() async throws {
        for seed in UInt64(98111)..<98123 {
            for count in 2...3 {
                let root = try makeSandboxDirectory("sync-reread-older"), old = Int(seed % UInt64(count))
                if let problem = try await RereadHistory.replay(seed: seed, count: count, old: old, rounds: 4, root: root) {
                    XCTFail("Seed \(seed), \(count) devices, \(old) older: \(problem)")
                }
            }
        }
    }
}

// MARK: - An audiobook's bookmarks, moved with the sound

extension SyncMergePropertyTests {
    /// The merge must not send another device the end of the book because
    /// a damaged index here said every time was past its end (B213).
    func testAStoredClockMustBeValidBeforeItCanMoveListening() throws {
        let book = Fixtures.book(format: .audio, md5: "shorter")
        let package = book.tmbDirectory
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        let chapter = Chapter(text: String(repeating: " ", count: 900))
        var layout = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        try book.saveBookInfoThrowing(contentIndex: layout)
        XCTAssertNotNil(AudioEditHistoryStore.edition(of: book))

        // Still decodable, but the total disagrees with the only chapter.
        layout.totalCharacterCount = 0
        try book.saveBookInfoThrowing(contentIndex: layout)
        XCTAssertEqual(try BookInfo.load(from: package).contentIndex?.totalCharacterCount, 0)
        XCTAssertNil(AudioEditHistoryStore.edition(of: book))
        XCTAssertThrowsError(try NarratedPlaces.narration(of: book))
    }

    /// A cover or transcript may have to wait while a book is open. A
    /// position and bookmark on the sound here land at once. Only a change
    /// of recording must wait, even if we could use an earlier cut (B213).
    func testPendingPackageDoesNotHoldUpListeningOnTheSameRecording() throws {
        for tracks in [false, true] {
            var book = Fixtures.book(format: .audio, md5: "here")
            book.readingPosition = ReadingPosition(characterOffset: 4)
            let held = Fixtures.content(of: book, manifest: "held")
            let pending = Fixtures.content(of: book, manifest: "transcript")
            let chapter = Chapter(title: "", text: String(repeating: " ", count: 100), headings: [])
            let index = BookContentIndex.build(fromChapters: [chapter, chapter], format: .audio,
                                               audioFilePaths: tracks ? ["a.wav", "b.wav"] : nil)
            let earlier = AudioEditPlaces.File(book: tracks ? "here" : "before", track: tracks ? "a.wav" : nil)
            let file = AudioEditPlaces.File(book: "here", track: tracks ? "a.wav" : nil, render: tracks ? "cut" : nil)
            let change = AudioEditPlaces.Change(from: earlier, to: file, route: .init())
            let edition = AudioEditPlaces.Edition(book: "here", index: index, changes: [change], renders: ["a.wav": "cut"])
            var calls = 0
            let position = SyncKey.book(book.id, .position)
            let bookmark = SyncKey.bookmark(book: book.id, id: UUID())
            let companion = try XCTUnwrap(bookmark.audioPlaceKey)
            // The same numbers can name two different recordings.
            func merge(_ source: AudioEditPlaces.File, into library: Library, holding: SyncContent) -> SyncApplication {
                var place = ReadingPosition(characterOffset: 37)
                place.lastUpdated = Date(timeIntervalSince1970: 50)
                let mark = AudioEditPlaces.Mark(file: source, at: place.place)
                place.audioPlace = mark
                let note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 37, dateCreated: place.lastUpdated)
                let entries = [
                    Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(pending), wall: 2),
                    Fixtures.entry(position, SyncValueCoding.json(place), wall: 2),
                    Fixtures.entry(bookmark, SyncValueCoding.json(SyncBookmarkValue(note)), wall: 2),
                    Fixtures.entry(companion, SyncValueCoding.json(mark), wall: 2)
                ]
                return SyncMerge.apply(Fixtures.registers(entries), to: library, voices: nil, held: [book.id: holding]) { _ in
                    calls += 1
                    return edition
                }
            }
            let library = Fixtures.library(books: [book])
            let landed = merge(file, into: library, holding: held)
            XCTAssertEqual(landed.library.books.first?.readingPosition?.characterOffset, 37)
            XCTAssertEqual(landed.library.books.first?.bookmarks.first?.audioPlace?.file, file)
            XCTAssertTrue(landed.booksAwaitingFiles.isEmpty)
            XCTAssertEqual(calls, tracks ? 1 : 0, "Look up all the book's places together")
            calls = 0
            let again = merge(file, into: landed.library, holding: pending)
            XCTAssertEqual(again.library, landed.library)
            XCTAssertEqual(calls, 0, "An unchanged book must not open its package at every sync")
            let waiting = merge(earlier, into: library, holding: held)
            XCTAssertEqual(waiting.library, library)
            XCTAssertTrue(waiting.booksAwaitingFiles.contains(book.id))
            XCTAssertFalse(waiting.appliedKeys.contains(position))
            XCTAssertFalse(waiting.appliedKeys.contains(bookmark))
            XCTAssertTrue(waiting.entriesToRecord.isEmpty)
        }
    }

    /// Both clocks change when a section is cut. A late position or
    /// bookmark in an unrecorded paragraph must keep its exact word.
    func testLateSectionBookmarkAndPositionKeepTheUnrecordedWord() throws {
        let book = Fixtures.book(format: .audio, md5: "edited")
        /// A single section, shortened by a second at the start.
        func index(_ duration: Int) -> BookContentIndex {
            let chapter = Chapter(title: "Log", text: String(repeating: " ", count: duration * 10))
            let segment = AudioSegment(title: "Log", file: "a.wav", startTime: 0, endTime: Double(duration))
            return BookContentIndex.build(fromChapters: [chapter], format: .audio, audioSegments: [segment])
        }
        let current = index(2)
        let step = AudioSectionClock.Step(old: .init(start: 0, end: 1), new: .init(start: 0, end: 0))
        var sections = try AudioEditPlaces.Sections(
            book: book.md5Hash, track: .init(before: "a.wav", after: "a.wav"), previous: index(3),
            current: current, from: nil, to: .init(duration: 3, steps: [step])
        )
        let passage = TranscriptPassageMark(chapter: 0, cursor: 18, entry: 5, offset: 4, words: "before")
        var destination = TranscriptPassageMark(chapter: 0, cursor: 8, entry: 4, offset: 0, words: "after")
        sections.passages = [0: [5: .init(old: passage.words, new: destination)]]
        let change = AudioEditPlaces.Change(from: .init(book: "earlier"), to: .init(book: book.md5Hash),
                                            route: .init(), sections: sections)
        let edition = AudioEditPlaces.Edition(book: book.md5Hash, index: current, changes: [change])
        var place = ReadingPosition(characterOffset: 18)
        let mark = AudioEditPlaces.Mark(file: change.from, at: place.place)
        place.audioPlace = mark
        place.passage = passage
        let note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 18, label: "Reread")
        let key = SyncKey.bookmark(book: book.id, id: note.id)
        let entries = [
            Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(place), wall: 2),
            Fixtures.entry(key, SyncValueCoding.json(SyncBookmarkValue(note)), wall: 2),
            Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), SyncValueCoding.json(mark), wall: 2),
            Fixtures.entry(try XCTUnwrap(key.passageKey), SyncValueCoding.json(passage), wall: 2)
        ]
        let updated = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(books: [book]), voices: nil, held: [:]) { _ in edition }
        let row = try XCTUnwrap(updated.library.books.first)
        destination.offset = passage.offset
        XCTAssertEqual(row.bookmarks.first?.passage, destination)
        XCTAssertEqual(row.readingPosition?.passage, destination)
        XCTAssertEqual(row.readingPosition?.characterOffset, 8)
        XCTAssertEqual(row.bookmarks.first?.characterOffset, 8)
    }

    /// The phone reads on while the Mac cuts ten seconds. A later sync of
    /// either device must neither undo the reading nor apply the cut twice.
    func testLaterListeningAndNewBookmarkFollowACut() async throws {
        let root = try makeSandboxDirectory("sync-listen-on")
        let book = SyncTestFixtures.book(format: .audio, md5: "original")
        let old = SyncTestFixtures.library(books: [book])
        var phone = try SyncHistory.Device(1, root: root, library: old, time: 1_000)
        var mac = try SyncHistory.Device(2, root: root, library: old, time: 1_000)
        try await phone.record()
        try await mac.receive(phone.entries, time: 1_010)
        let entry = AudioEditEntry(id: UUID(), madeAt: Date(), edit: .cut(AudioTimeRange(start: 10, end: 20)))
        var route = AudioEditorTimeMap.Route()
        route.make(.init(entry, before: 100, after: 90))
        let cut = AudioEditPlaces.Change(from: .init(book: "original"), to: .init(book: "shorter"), route: route)
        let chapter = Chapter(title: "", text: String(repeating: " ", count: 900), headings: [])
        let index = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        let edition = AudioEditPlaces.Edition(book: "shorter", index: index, changes: [cut])
        mac.library.edit(book.id) { $0.md5Hash = "shorter" }
        phone.library.edit(book.id) { row in
            var place = ReadingPosition(characterOffset: 620, globalCharacterOffset: 620)
            place.lastUpdated = Date(timeIntervalSince1970: 1_020)
            place.audioPlace = .init(file: cut.from, at: .init(chapter: 0, offset: 620))
            place.passage = TranscriptPassageMark(chapter: 0, cursor: 620, entry: 5, offset: 2, words: "old position")
            row.readingPosition = place
            var mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 160, label: "note", dateCreated: place.lastUpdated)
            mark.audioPlace = .init(file: cut.from, at: .init(chapter: 0, offset: 160))
            mark.passage = TranscriptPassageMark(chapter: 0, cursor: 160, entry: 2, offset: 7, words: "old note")
            row.bookmarks = [mark]
        }
        try phone.reopen(1_025)
        try await phone.record()
        let id = try XCTUnwrap(phone.library.books.first?.bookmarks.first?.id)
        let mark = try XCTUnwrap(phone.entries.first { $0.key == .bookmark(book: book.id, id: id) })
        XCTAssertNil(mark.value["audioPlace"], "An extra member is a change to a 0.6.11 bookmark")
        let companion = try XCTUnwrap(mark.key.audioPlaceKey)
        XCTAssertEqual(SyncKey(text: companion.text), companion)
        XCTAssertEqual(phone.entries.first { $0.key == companion }?.stamp, mark.stamp)
        try await mac.receive(phone.entries, time: 1_030, edition: edition)
        let moved = try XCTUnwrap(mac.library.books.first)
        XCTAssertEqual(moved.readingPosition?.characterOffset, 520)
        XCTAssertEqual(moved.readingPosition?.globalCharacterOffset, 520)
        XCTAssertEqual(moved.readingPosition?.lastUpdated, Date(timeIntervalSince1970: 1_021))
        XCTAssertEqual(moved.bookmarks.first?.characterOffset, 100, "Inside a cut goes to the join")
        XCTAssertEqual(moved.bookmarks.first?.label, "note")
        XCTAssertNil(moved.readingPosition?.passage)
        XCTAssertNil(moved.bookmarks.first?.passage)
        let passage = try XCTUnwrap(mark.key.passageKey)
        XCTAssertEqual(Fixtures.registers(mac.entries).entries[passage]?.value, .null)
        // The corrected number must wait on the phone while it still plays the old file.
        try await phone.receive(mac.entries, time: 1_040)
        XCTAssertEqual(phone.library.books.first?.readingPosition?.characterOffset, 620)
        XCTAssertEqual(phone.library.books.first?.bookmarks.first?.characterOffset, 160)
        phone.library.edit(book.id) { $0.md5Hash = "shorter" }
        try await phone.receive(mac.entries, time: 1_050, edition: edition)
        let steady = mac.entries
        try await mac.receive(phone.entries, time: 1_060, edition: edition)
        XCTAssertEqual(phone.library.books.first?.readingPosition, moved.readingPosition)
        XCTAssertEqual(phone.library.books.first?.bookmarks, moved.bookmarks)
        XCTAssertEqual(SyncTestFixtures.registers(mac.entries), SyncTestFixtures.registers(steady))
    }

    /// The chapters and times can stay identical across Replace Existing.
    /// A later rename must name the replacement or the device with that
    /// very file will wait indefinitely for the discarded recording (B213).
    func testBookmarkRenamedAfterReplacingAudioNamesTheNewRecording() throws {
        var old = Fixtures.book(format: .audio, md5: "discarded")
        var new = old
        new.md5Hash = "replacement"
        let layout = BookContentIndex.build(fromChapters: [Chapter(text: String(repeating: " ", count: 100))], format: .audio)
        let source = AudioEditPlaces.TextSource(at: .init(chapter: 0, offset: 730), anchor: nil)
        var position = ReadingPosition(characterOffset: 62)
        position.audioPlace = AudioEditPlaces.Edition(book: old.md5Hash, index: layout).mark(at: position.place, from: source)
        old.readingPosition = position
        var bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 62)
        bookmark.audioPlace = position.audioPlace
        old.bookmarks = [bookmark]
        let carried = DuplicateReplacement.carriedPlaces(
            of: old, copy: new, oldText: { throw CocoaError(.fileReadNoSuchFile) }, newText: { nil },
            oldIndex: { layout }, newIndex: { layout }
        )
        XCTAssertEqual(carried.position?.lastUpdated, position.lastUpdated)
        XCTAssertEqual(carried.position?.audioPlace?.file.book, new.md5Hash)
        XCTAssertEqual(carried.position?.audioPlace?.text, source)
        var renamed = try XCTUnwrap(carried.bookmarks.first)
        renamed.label = "Réponse"
        let key = SyncKey.bookmark(book: new.id, id: renamed.id)
        let value = SyncValueCoding.json(SyncBookmarkValue(renamed))
        let entries = [
            Fixtures.entry(key, key.wireValue(value), wall: 2),
            Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), try XCTUnwrap(value["audioPlace"]), wall: 2)
        ]
        let applied = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(books: [new]), voices: nil)
        XCTAssertTrue(applied.booksAwaitingFiles.isEmpty)
        let arrived = try XCTUnwrap(applied.library.books.first?.bookmarks.first)
        XCTAssertEqual(arrived.label, renamed.label)
        XCTAssertEqual(arrived.audioPlace?.text, source)
        XCTAssertEqual(arrived.place, bookmark.place)
    }

    /// A replacement can leave every number and date alone. Send which
    /// recording owns the times once, even from the device that received
    /// the original bookmark. Never put a new field on its wire value.
    func testUnchangedTimesInAReplacementTravelOnce() async throws {
        let root = try makeSandboxDirectory("replaced-same-times")
        var book = Fixtures.book(format: .audio, md5: "earlier")
        var mac = try SyncHistory.Device(1, root: root, library: Fixtures.library(books: [book]), time: 1_000)
        var phone = try SyncHistory.Device(2, root: root, library: mac.library, time: 1_000)
        var position = ReadingPosition(characterOffset: 40)
        position.lastUpdated = Date(timeIntervalSince1970: 950)
        position.audioPlace = .init(file: .init(book: book.md5Hash), at: position.place)
        var bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 40, dateCreated: position.lastUpdated)
        bookmark.audioPlace = position.audioPlace
        book.readingPosition = position
        book.bookmarks = [bookmark]
        mac.library.books = [book]
        try await mac.record()
        try await phone.receive(mac.entries, time: 1_010)
        XCTAssertEqual(phone.library.books.first?.bookmarks, book.bookmarks)

        // Replace Existing carried the same two places onto another recording.
        var copy = book
        copy.md5Hash = "replacement"
        position.audioPlace = .init(file: .init(book: copy.md5Hash), at: position.place)
        bookmark.audioPlace = position.audioPlace
        copy.readingPosition = position
        copy.bookmarks = [bookmark]
        phone.library.books = [copy]
        try await phone.record()
        let sent = Fixtures.registers(phone.entries)
        let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
        XCTAssertNil(sent.entries[key]?.value["audioPlace"])
        XCTAssertEqual(sent.entries[try XCTUnwrap(key.audioPlaceKey)]?.value, SyncValueCoding.json(bookmark.audioPlace))
        XCTAssertEqual(sent.entries[.book(book.id, .position)]?.value, SyncValueCoding.json(position))

        // The file has now arrived at the Mac, which still has its old places.
        mac.library.edit(book.id) { $0.md5Hash = copy.md5Hash }
        try await mac.receive(phone.entries, time: 1_020)
        XCTAssertEqual(mac.library.books.first?.bookmarks, [bookmark])
        XCTAssertEqual(mac.library.books.first?.readingPosition, position)
        try await phone.receive(mac.entries, time: 1_030)
        XCTAssertEqual(Fixtures.registers(phone.entries), sent)
    }

    /// The listener stops in a passage that nobody recorded (FR113), beside a note on it. Another device takes both word
    /// for word. An earlier TextMouth there has only their time: it renames the note and listens on, and back on the phone
    /// the note still names its words. It has them there too, once that TextMouth is updated and syncs.
    func testANoteInAPassageComesBackFromAnOlderDevice() async throws {
        let root = try makeSandboxDirectory("sync-passage")
        var book = Fixtures.book(format: .audio, md5: "novel")
        var phone = try SyncHistory.Device(1, root: root, library: Fixtures.library(books: [book]), time: 1_000)
        var mac = try SyncHistory.Device(2, root: root, library: phone.library, time: 1_000)
        let words = TranscriptPassageMark(chapter: 0, cursor: 24, entry: 2, offset: 7, words: "digest")
        var position = ReadingPosition(characterOffset: 24)
        position.lastUpdated = Date(timeIntervalSince1970: 950)
        position.passage = words
        var note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 24, label: "Who rows?", dateCreated: position.lastUpdated)
        note.passage = words
        book.readingPosition = position
        book.bookmarks = [note]
        phone.library.books = [book]
        try await phone.record()
        let key = SyncKey.bookmark(book: book.id, id: note.id), beside = try XCTUnwrap(key.passageKey)
        let sent = Fixtures.registers(phone.entries)
        XCTAssertNil(sent.entries[key]?.value["passage"])
        XCTAssertEqual(sent.entries[beside]?.value, SyncValueCoding.json(words))
        XCTAssertEqual(sent.entries[beside]?.stamp, sent.entries[key]?.stamp)
        try await mac.receive(phone.entries, time: 1_010)
        XCTAssertEqual(mac.library.books.first?.readingPosition, position)
        XCTAssertEqual(mac.library.books.first?.bookmarks, [note])
        XCTAssertEqual(Fixtures.registers(mac.entries), sent, "Nothing to answer")

        // The earlier version has the note without its words.
        mac.library.edit(book.id) { row in
            note.passage = nil
            note.label = "Who is rowing?"
            row.bookmarks = [note]
            row.readingPosition = ReadingPosition(characterOffset: 300)
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 1_020)
        }
        try mac.reopen(1_025)
        try await mac.record()
        let answer = Fixtures.registers(mac.entries)
        XCTAssertEqual(answer.entries[beside], sent.entries[beside], "The words stay as the phone sent them")
        try await phone.receive(mac.entries, time: 1_030)
        try await mac.receive(phone.entries, time: 1_040)
        for device in [phone, mac] {
            let row = try XCTUnwrap(device.library.books.first)
            XCTAssertEqual(row.bookmarks.map(\.label), ["Who is rowing?"])
            XCTAssertEqual(row.bookmarks.first?.passage, words)
            XCTAssertEqual(row.readingPosition?.characterOffset, 300)
            XCTAssertNil(row.readingPosition?.passage)
            XCTAssertEqual(Fixtures.registers(device.entries), answer, "Neither has anything to answer")
        }
    }

    /// The other device misses a move and sees the bookmark only on
    /// returning to its old tick. Its original passage is no longer
    /// valid, even though the regular bookmark fields are identical.
    func testSyncDoesNotRestoreAPassageAfterMovingAwayAndBack() async throws {
        let root = try makeSandboxDirectory("sync-retired-passage")
        var book = Fixtures.book(format: .audio, md5: "novel")
        var phone = try SyncHistory.Device(1, root: root, library: Fixtures.library(books: [book]), time: 1_000)
        var mac = try SyncHistory.Device(2, root: root, library: phone.library, time: 1_000)
        var note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 24, label: "Fare", dateCreated: Date(timeIntervalSince1970: 950))
        note.passage = TranscriptPassageMark(chapter: 0, cursor: 24, entry: 2, offset: 7, words: "digest")
        book.bookmarks = [note]
        phone.library.books = [book]
        try await phone.record()
        try await mac.receive(phone.entries, time: 1_010)
        XCTAssertEqual(mac.library.books.first?.bookmarks, [note])
        for tick in [25, 24] {
            note.characterOffset = tick
            phone.library.edit(book.id) { $0.bookmarks = [note] }
            try await phone.record()
        }
        let beside = try XCTUnwrap(SyncKey.bookmark(book: book.id, id: note.id).passageKey)
        XCTAssertEqual(Fixtures.registers(phone.entries).entries[beside]?.value, .null)
        try await mac.receive(phone.entries, time: 1_020)
        XCTAssertNil(note.passage)
        XCTAssertEqual(mac.library.books.first?.bookmarks, [note])
        try await phone.receive(mac.entries, time: 1_030)
        XCTAssertEqual(phone.library.books.first?.bookmarks, [note])
        XCTAssertEqual(Fixtures.registers(mac.entries), Fixtures.registers(phone.entries))
    }

    /// Two devices can play the very same track under different chapter
    /// numbers. Neither may answer the other with its own numbering (B213).
    func testListeningAfterARearrangementUsesTheTrackOnce() throws {
        let book = Fixtures.book(format: .audio, md5: "folder")
        let chapter = Chapter(title: "", text: String(repeating: " ", count: 100), headings: [])
        // Only the manifest changes. The second track moves to the start.
        func layout(_ paths: [String]) -> BookContentIndex {
            BookContentIndex.build(fromChapters: [chapter, chapter], format: .audio, audioFilePaths: paths)
        }
        let old = layout(["one.mp3", "two.mp3"])
        let new = layout(["two.mp3", "one.mp3"])
        let there = AudioEditPlaces.Edition(book: book.md5Hash, index: old)
        let here = there.rearranged(new)
        var position = ReadingPosition(chapterIndex: 1, characterOffset: 21, globalCharacterOffset: 121)
        position.lastUpdated = Date(timeIntervalSince1970: 100)
        position.audioPlace = try XCTUnwrap(there.mark(at: position.place))
        var bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 21, dateCreated: position.lastUpdated)
        bookmark.audioPlace = position.audioPlace
        let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
        let other = try XCTUnwrap(key.audioPlaceKey)
        let value = SyncValueCoding.json(SyncBookmarkValue(bookmark))
        let entries = [
            Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(position), wall: 1),
            Fixtures.entry(key, key.wireValue(value), wall: 2),
            Fixtures.entry(other, SyncValueCoding.json(bookmark.audioPlace), wall: 2)
        ]
        let winners = Fixtures.registers(entries)
        let applied = SyncMerge.apply(winners, to: Fixtures.library(books: [book]), voices: nil, audioEdition: { _ in here })
        let row = try XCTUnwrap(applied.library.books.first)
        XCTAssertEqual(row.readingPosition?.place, .init(chapter: 0, offset: 21))
        XCTAssertEqual(row.readingPosition?.globalCharacterOffset, 21)
        XCTAssertEqual(row.bookmarks.first?.place, row.readingPosition?.place)
        XCTAssertTrue(applied.entriesToRecord.isEmpty)
        XCTAssertEqual(TrackPlaces.moved(row.relocatablePlaces, from: old, to: new), row.relocatablePlaces)
        let earlier = PlaceRelocator.Places(position: position, bookmarks: [bookmark])
        XCTAssertEqual(TrackPlaces.moved(earlier, from: old, to: new), row.relocatablePlaces)
        XCTAssertEqual(here.opening(earlier), row.relocatablePlaces)
        let again = SyncMerge.apply(winners, to: applied.library, voices: nil, audioEdition: { _ in here })
        XCTAssertEqual(again.library, applied.library)
        XCTAssertTrue(again.entriesToRecord.isEmpty)
    }

    /// A download can bring places before its manifest. An edit to a
    /// third order must follow the named track, even before the reader
    /// opens. An older app's changed numbers still outrank a stale mark.
    func testEditingATrackOrderWithPlacesFromAnotherOrder() throws {
        let track = Chapter(text: String(repeating: " ", count: 100))
        // The same three tracks in the order each device knew.
        func order(_ names: [String]) -> BookContentIndex {
            BookContentIndex.build(fromChapters: [track, track, track], format: .audio, audioFilePaths: names)
        }
        let remote = AudioEditPlaces.Edition(book: "folder", index: order(["un.mp3", "deux.mp3", "trois.mp3"]))
        let local = order(["deux.mp3", "trois.mp3", "un.mp3"])
        let edited = order(["trois.mp3", "un.mp3", "deux.mp3"])
        var position = ReadingPosition(characterOffset: 21, globalCharacterOffset: 21)
        position.audioPlace = try XCTUnwrap(remote.mark(at: position.place))
        var first = Bookmark(number: 1, chapterIndex: 0, characterOffset: 21)
        first.audioPlace = position.audioPlace
        var changed = Bookmark(number: 2, chapterIndex: 0, characterOffset: 21)
        // The older app moved this bookmark from chapter 2 to chapter 0.
        changed.audioPlace = try XCTUnwrap(remote.mark(at: .init(chapter: 2, offset: 21)))
        let places = PlaceRelocator.Places(position: position, bookmarks: [first, changed])
        let moved = TrackPlaces.moved(places, from: local, to: edited)
        XCTAssertEqual(moved.position?.place, .init(chapter: 1, offset: 21))
        XCTAssertEqual(moved.position?.globalCharacterOffset, 121)
        XCTAssertEqual(moved.bookmarks.first?.place, moved.position?.place)
        XCTAssertEqual(moved.bookmarks.last?.place, .init(chapter: 2, offset: 21))
        XCTAssertNil(moved.bookmarks.last?.audioPlace)
        XCTAssertEqual(remote.rearranged(edited).opening(moved), moved)
    }

    /// A stored offset can fit on its own and still overflow the file's
    /// clock in chapter two. Neither the editor nor sync may use it (B213).
    func testAnOffsetThatOverflowsOnlyInALaterChapterStaysPut() throws {
        try TestMachine.skipUnlessGitHubRunner("An unchecked addition could end the test host")
        let chapter = Chapter(text: String(repeating: " ", count: 10))
        let layout = BookContentIndex.build(fromChapters: [chapter, chapter], format: .audio)
        let place = AudioEditPlaces.Place(chapter: 1, offset: .max)
        let file = AudioEditPlaces.Edition(book: "spoken", index: layout)
        let mark = try XCTUnwrap(file.mark(at: place))
        XCTAssertNil(file.moved(mark))
        XCTAssertNil(AudioEditPlaces.move(place, along: .init(), track: nil, from: layout, to: layout))
        let valid = AudioEditPlaces.Place(chapter: 1, offset: 9)
        XCTAssertEqual(AudioEditPlaces.move(valid, along: .init(), track: nil, from: layout, to: layout), valid)
    }

    /// A linked route file can supply another book's edits. A linked
    /// folder could also put the new route into that book (B213).
    func testSavedRoutesStayInsideTheirBook() throws {
        let root = try makeSandboxDirectory("linked-routes")
        let files = FileManager.default
        let other = root.appendingPathComponent("other.tmb")
        let outside = AudioEditPackage.routesURL(in: other)
        try files.createDirectory(at: AudioEditPackage.folder(in: other), withIntermediateDirectories: true)
        let empty = Data("[]".utf8)
        try empty.write(to: outside)
        let move = AudioEditPlaces.Move(of: Fixtures.book(format: .audio, md5: "old"), along: .init())
        let save = AudioEditUnfinishedSave(before: .init(path: "un.wav"), after: .init(path: "un.wav"), move: move)
        for folder in [true, false] {
            let package = root.appendingPathComponent(folder ? "folder.tmb" : "file.tmb")
            let link = folder ? AudioEditPackage.folder(in: package) : AudioEditPackage.routesURL(in: package)
            try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertEqual(try AudioEditHistoryStore.routes(in: package), [])
            try files.createSymbolicLink(at: link, withDestinationURL: folder ? AudioEditPackage.folder(in: other) : outside)
            XCTAssertThrowsError(try AudioEditHistoryStore.routes(in: package)) { error in
                XCTAssertEqual(error as? AudioEditError, .fileOutsidePackage)
            }
            XCTAssertThrowsError(try AudioEditHistoryStore.keepRoute(of: save, in: package, bookFile: "un.wav", bookHash: "new"))
            XCTAssertEqual(try Data(contentsOf: outside), empty)
            XCTAssertTrue(FileImportService.isSymbolicLink(link))
        }
    }

    /// A link in the place of the edits folder, or of anything TextMouth
    /// keeps in it, leads to another book's edits. They aren't taken for this
    /// book's, and no change, not even starting over, reaches them or their
    /// takes (FU134).
    func testNoChangeReachesAnotherBooksEditsThroughALink() throws {
        let root = try makeSandboxDirectory("linked-edits")
        let files = FileManager.default
        let bookFile = "un.wav"
        let other = root.appendingPathComponent("other.tmb")
        let theirs = AudioEditPackage.folder(in: other)
        for name in ["originals", "takes", "takes-set-aside"] {
            try files.createDirectory(at: theirs.appendingPathComponent(name), withIntermediateDirectories: true)
            try Data(name.utf8).write(to: theirs.appendingPathComponent("\(name)/one.caf"))
        }
        let second = AudioTimeRange(start: 0, end: 1)
        var list = AudioEditList(audioFile: bookFile)
        let take = AudioEditTake(file: "\(AudioEditPackage.takesFolder)/one.caf", range: second)
        list.record(.replace(second, with: take), at: Date(timeIntervalSince1970: 0))
        try AudioEditHistoryStore.write(AudioEditHistory(files: [list]), source: .noRecord, toPackage: other, bookFile: bookFile)
        try Data("[]".utf8).write(to: AudioEditPackage.routesURL(in: other))
        let paths = try FolderContents.allRegularFilePaths(in: other).sorted()
        func bytes() throws -> [Data] { try paths.map { try Data(contentsOf: other.appendingPathComponent($0)) } }
        let before = try bytes()

        for name in ["", "edits.json", "places.json", "originals", "takes", "takes-set-aside"] {
            let package = root.appendingPathComponent("linked-\(name).tmb")
            let folder = AudioEditPackage.folder(in: package)
            let link = name.isEmpty ? folder : folder.appendingPathComponent(name)
            try files.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: bookFile), .found(AudioEditHistory(), .noRecord), name)
            try files.createSymbolicLink(at: link, withDestinationURL: name.isEmpty ? theirs : theirs.appendingPathComponent(name))

            XCTAssertEqual(AudioEditHistoryStore.read(fromPackage: package, bookFile: bookFile), .linkedElsewhere, name)
            for startingOver in [false, true] {
                XCTAssertThrowsError(try AudioEditHistoryStore.update(package: package, bookFile: bookFile, startingOver: startingOver) { history in
                    history.setList(AudioEditList(audioFile: bookFile))
                }, name) { error in
                    XCTAssertEqual(error as? AudioEditError, .fileOutsidePackage, name)
                }
            }
            XCTAssertThrowsError(
                try AudioEditHistoryStore.write(AudioEditHistory(), source: .noRecord, toPackage: package, bookFile: bookFile), name
            )
            XCTAssertThrowsError(try AudioEditHistoryStore.routes(in: package), name)
            XCTAssertEqual(try FolderContents.allRegularFilePaths(in: other).sorted(), paths, name)
            XCTAssertEqual(try bytes(), before, name)
            XCTAssertTrue(FileImportService.isSymbolicLink(link), name)
        }
    }

    /// A stopped 0.6.14 save names both tracks but lacks the old book
    /// checksum. Keep the cut for late places in a folder. For a single
    /// file the missing checksum would require guessing the source.
    func testFinishingAnOlderTrackSaveKeepsItsCutForLatePlaces() throws {
        let package = try makeSandboxDirectory("older-track-save")
        try FileManager.default.createDirectory(at: AudioEditPackage.folder(in: package), withIntermediateDirectories: true)
        let edit = AudioEditEntry(id: UUID(), madeAt: Date(), edit: .cut(AudioTimeRange(start: 0, end: 2)))
        var route = AudioEditorTimeMap.Route()
        route.make(.init(edit, before: 10, after: 8))
        let move = try XCTUnwrap(SyncValueCoding.decode(AudioEditPlaces.Move.self, from: .object([
            "route": SyncValueCoding.json(route), "bookmarks": .object([:])
        ])))
        XCTAssertNil(move.bookHash)
        var save = AudioEditUnfinishedSave(
            before: .init(path: "audio/un.wav", checksum: "raw"),
            after: .init(path: "audio/un.m4a", checksum: "cut", renderedAt: Date()),
            move: move
        )
        try AudioEditHistoryStore.keepRoute(of: save, in: package, bookFile: "audio", bookHash: "folder")
        let changes = try AudioEditHistoryStore.routes(in: package)
        let layout = BookContentIndex.build(fromChapters: [Chapter(text: String(repeating: " ", count: 80))],
                                            format: .audio, audioFilePaths: ["un.m4a"])
        let now = AudioEditPlaces.Edition(book: "folder", index: layout, changes: changes, renders: ["un.m4a": "cut"])
        let late = AudioEditPlaces.Mark(file: .init(book: "folder", track: "un.wav"), at: .init(chapter: 0, offset: 70))
        XCTAssertEqual(now.moved(late)?.at.offset, 50)

        // Neither a missing render nor an unidentified earlier render
        // can safely stand for the unedited track.
        var damaged = save
        damaged.after.checksum = nil
        try AudioEditHistoryStore.keepRoute(of: damaged, in: package, bookFile: "audio", bookHash: "folder")
        damaged = save
        damaged.before.renderedAt = Date()
        damaged.before.checksum = nil
        damaged.after.checksum = "another"
        try AudioEditHistoryStore.keepRoute(of: damaged, in: package, bookFile: "audio", bookHash: "folder")
        save.before.path = "un.wav"
        save.after.path = "un.m4a"
        try AudioEditHistoryStore.keepRoute(of: save, in: package, bookFile: "un.m4a", bookHash: "single")
        XCTAssertEqual(try AudioEditHistoryStore.routes(in: package), changes)
    }

    /// A late place from a later chapter names time on the entire file.
    /// Stop at the file in hand, even where an undo leads back to it.
    func testAPlaceCrossesOnlyTheSavesBetweenTheTwoFiles() throws {
        let chapter = Chapter(title: "", text: String(repeating: " ", count: 100), headings: [])
        let before = BookContentIndex.build(fromChapters: [chapter, chapter], format: .audio)
        let book = AudioEditPlaces.Edition(book: "a", index: before)
        let original = try XCTUnwrap(book.mark(at: .init(chapter: 1, offset: 20)))
        let edit = AudioEditEntry(id: UUID(), madeAt: Date(), edit: .cut(AudioTimeRange(start: 0, end: 5)))
        var route = AudioEditorTimeMap.Route()
        route.make(.init(edit, before: 20, after: 15))
        let first = AudioEditPlaces.Change(from: original.file, to: .init(book: "b"), route: route)
        let second = AudioEditPlaces.Change(from: first.to, to: .init(book: "c"), route: route)
        let after = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        let current = AudioEditPlaces.Edition(book: "c", index: after, changes: [first, second])
        let now = try XCTUnwrap(current.moved(original))
        XCTAssertEqual(now.at, .init(chapter: 0, offset: 20))
        XCTAssertEqual(current.moved(now), now)
        XCTAssertNil(book.moved(now))
        let loop = AudioEditPlaces.Change(from: first.to, to: first.from, route: route)
        let separate = AudioEditPlaces.Edition(book: "c", index: after, changes: [first, loop])
        XCTAssertNil(separate.moved(original))
        XCTAssertEqual(separate.moved(now), now)
    }

    /// A bookmark in an interval cut out and then restored is already
    /// right in the restored sound. Going to the cut's join even once
    /// loses the time inside it. This covers a new file name too (B213).
    func testALateBookmarkInsideAnUndoneCutKeepsItsExactTime() throws {
        let chapter = Chapter(text: String(repeating: " ", count: 100))
        let index = BookContentIndex.build(fromChapters: [chapter], format: .audio, audioFilePaths: ["two.m4a"])
        let old = AudioEditPlaces.File(book: "folder", track: "two.flac")
        let cut = AudioEditPlaces.File(book: "folder", track: "two.m4a", render: "shorter")
        let restored = AudioEditPlaces.File(book: "folder", track: "two.m4a", render: "whole")
        let entry = AudioEditEntry(id: UUID(), madeAt: Date(), edit: .cut(AudioTimeRange(start: 2, end: 5)))
        let crossing = AudioEditorTimeMap.Crossing(entry, before: 10, after: 7)
        var first = AudioEditorTimeMap.Route(), second = AudioEditorTimeMap.Route()
        first.make(crossing)
        XCTAssertTrue(second.undo(crossing))
        let edition = AudioEditPlaces.Edition(book: "folder", index: index, changes: [
            .init(from: old, to: cut, route: first), .init(from: cut, to: restored, route: second)
        ], renders: ["two.m4a": "whole"])
        let inside = AudioEditPlaces.Place(chapter: 0, offset: 36)
        let late = try XCTUnwrap(edition.moved(.init(file: old, at: inside)))
        XCTAssertEqual(late.at, inside)
        XCTAssertEqual(late.file, restored)
        XCTAssertEqual(edition.moved(.init(file: cut, at: inside))?.at.offset, 66)
    }

    /// The phone reads and adds a bookmark at letter 101, then takes a
    /// narration. The Mac sends a different text before either syncs (B272).
    func testALaterTextWinsOverTimesSentByAnotherDevice() async throws {
        let root = try makeSandboxDirectory("sync-text-over-audio")
        let book = Fixtures.book(md5: "first")
        let original = Fixtures.library(books: [book])
        var phone = try SyncHistory.Device(1, root: root, library: original, time: 1_000)
        var mac = try SyncHistory.Device(2, root: root, library: original, time: 1_000)
        try await phone.record()
        try await mac.receive(phone.entries, time: 1_005)
        let words = TextAnchor(before: "in", after: "line", fraction: 0.505)
        var read = book
        read.readingPosition = ReadingPosition(characterOffset: 101, anchor: words)
        let date = Date(timeIntervalSince1970: 1_010)
        read.readingPosition?.lastUpdated = date
        read.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 101, label: "ticket", dateCreated: date, anchor: words)]
        var recording = read
        recording.md5Hash = "spoken"
        recording.format = .audio
        let chapter = Chapter(text: String(repeating: " ", count: 2_000))
        let index = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        let converted = try NarratedPlaces.moved(
            placesOf: read, to: { .init(edition: .init(book: recording.md5Hash, index: index), words: nil) },
            oldText: nil, oldIndex: nil
        )
        recording.readingPosition = converted.places.position
        recording.bookmarks = converted.places.bookmarks
        XCTAssertEqual(recording.readingPosition?.characterOffset, 1_010)
        phone.library.books = [recording]
        try phone.reopen(1_020)
        try await phone.engine.recordContent(Fixtures.content(of: recording, manifest: "audio"), for: book.id)
        try await phone.record()
        var revised = book
        revised.md5Hash = "new"
        mac.library.books = [revised]
        try mac.reopen(1_030)
        let text = Fixtures.content(of: revised, manifest: "revised")
        try await mac.engine.recordContent(text, for: book.id)
        try await mac.receive(phone.entries, time: 1_040)
        let restored = try XCTUnwrap(mac.library.books.first)
        XCTAssertEqual(restored.readingPosition?.characterOffset, 101)
        XCTAssertEqual(restored.readingPosition?.anchor, words)
        XCTAssertEqual(restored.bookmarks, read.bookmarks)
        // The phone takes the winning text file, then its places, once.
        phone.library.edit(book.id) { $0.takeFiles(of: text) }
        try await phone.receive(mac.entries, time: 1_050)
        XCTAssertEqual(phone.library.books.first?.readingPosition, restored.readingPosition)
        XCTAssertEqual(phone.library.books.first?.bookmarks, read.bookmarks)
        let steady = Fixtures.registers(mac.entries)
        try await mac.receive(phone.entries, time: 1_060)
        XCTAssertEqual(Fixtures.registers(mac.entries), steady)
    }

    /// What the listener does with a bookmark on one device while the other's edit of the audio moves it.
    private enum MeanwhileElsewhere: CaseIterable { case nothing, deleted, renamed }

    /// A bookmark in an audiobook has no words, so an edit of the audio on the first device gives it other numbers. The
    /// move reaches the second device. It never brings back a bookmark that was deleted there before the edit, nor takes
    /// a name it was given there (B212), whichever device syncs first. A bookmark named there has the numbers of the audio
    /// there, which is what B213 is about. Nor does it with the clock of the first device, which made the bookmarks, three
    /// days ahead, and whichever device's ID is the later one (B278).
    func testAMovedBookmarkNeverUndoesAnEarlierChangeElsewhere() async throws {
        for meanwhile in MeanwhileElsewhere.allCases {
            for ahead: TimeInterval in [0, 3 * 86_400] {
                for numbers in [[1, 2], [2, 1]] {
                    for first in 0...1 {
                        try await moveBookmarks(meanwhile, clockAhead: ahead, numbers: numbers, first: first)
                    }
                }
            }
        }
    }

    /// Moves two bookmarks on the first of the devices `numbers`, whose clock is `ahead`, after `meanwhile` happened to the
    /// later one on the second. The device at `first` syncs first.
    private func moveBookmarks(_ meanwhile: MeanwhileElsewhere, clockAhead ahead: TimeInterval, numbers: [Int], first: Int) async throws {
        let kept = SyncTestFixtures.id(21), changed = SyncTestFixtures.id(22)
        let what = "\(meanwhile), clock \(Int(ahead)) s ahead, devices \(numbers), \(first) first"
        var book = SyncTestFixtures.book(id: SyncTestFixtures.id(3), title: "The Mill, read aloud")
        book.bookmarks = [(kept, 500), (changed, 900)].enumerated().map { index, mark in
            Bookmark(
                id: mark.0, number: index + 1, chapterIndex: 0, characterOffset: mark.1, label: "Race",
                dateCreated: Date(timeIntervalSince1970: 100)
            )
        }
        let library = SyncTestFixtures.library(books: [book]), root = try makeSandboxDirectory("sync-moved-\(first)")
        /// `time` on the clock of the device `index`.
        func clock(_ index: Int, _ time: TimeInterval) -> TimeInterval { index == 0 ? time + ahead : time }
        var devices = try numbers.enumerated().map {
            try SyncHistory.Device($0.element, root: root, library: library, time: clock($0.offset, 1_000))
        }
        /// The device `index` records its library at `time`, and takes what the other has sent.
        func sync(_ index: Int, at time: TimeInterval) async throws {
            try devices[index].reopen(clock(index, time))
            try await devices[index].record()
            try await devices[index].receive(devices[1 - index].entries, time: clock(index, time))
        }
        for index in [0, 1, 0] { try await sync(index, at: 1_100) }
        // The first device names both, so that their stamps have its clock.
        devices[0].library.edit(book.id) { row in
            for index in row.bookmarks.indices { row.bookmarks[index].label = "Sluice" }
        }
        for index in [0, 1] { try await sync(index, at: 1_150) }

        // The change on the second device comes first, and the edit on the first one after it, unheard of.
        devices[1].library.edit(book.id) { row in
            switch meanwhile {
            case .nothing: break
            case .deleted: row.bookmarks.removeAll { $0.id == changed }
            case .renamed: row.bookmarks[1].label = "Weir"
            }
        }
        try devices[1].reopen(clock(1, 1_200))
        try await devices[1].record()
        devices[0].library.edit(book.id) { row in
            for index in row.bookmarks.indices { row.bookmarks[index].characterOffset -= 50 }
        }
        for index in [0, 1] { try await sync(first == 0 ? index : 1 - index, at: 1_300 + Double(index)) }
        for index in [0, 1] { try await sync(index, at: 1_400 + Double(index)) }

        let marks = devices.map { $0.library.books.first?.bookmarks ?? [] }
        XCTAssertEqual(marks[0], marks[1], what)
        XCTAssertEqual(marks[0].first { $0.id == kept }?.characterOffset, 450, what)
        switch meanwhile {
        case .nothing: XCTAssertEqual(marks[0].map(\.characterOffset), [450, 850], what)
        case .deleted: XCTAssertEqual(marks[0].map(\.id), [kept], what)
        case .renamed: XCTAssertEqual(marks[0].map(\.label), ["Sluice", "Weir"], what)
        }
    }
}

// MARK: - A book removed while its audio is edited elsewhere

extension SyncMergePropertyTests {
    /// What the third device, which hasn't heard of the removal, does with the book.
    private enum UnawareOfTheRemoval: CaseIterable { case edited, editedThreeTimes, readAnew, listened }

    /// An edit of the audio moves the book's bookmarks and place, and a launch may read another title from its file, and
    /// nobody chose that: a book that another device removed stays removed, though the clock of a third one, which wrote
    /// the entries they follow, is hours or days ahead (B285). That holds whichever device's ID is the later one, whether the
    /// removal or the edit came first, and whether the removal went out at once or was held until Sync Now. Five minutes of
    /// listening are the listener's, and bring the book back.
    func testAnEditOfItsAudioNeverBringsARemovedBookBack() async throws {
        for deed in UnawareOfTheRemoval.allCases {
            for ahead: TimeInterval in [0, 7_200, 3 * 86_400] {
                for numbers in [[1, 2, 3], [1, 3, 2]] {
                    for removesFirst in [true, false] where removesFirst || ahead > 86_400 {
                        for isHeld in [true, false] {
                            let what = "\(deed), clock \(Int(ahead)) s ahead, devices \(numbers), \(removesFirst ? "removed" : "changed") first, \(isHeld ? "held" : "at once")"
                            let books = try await removeABook(whileElsewhere: deed, clockAhead: ahead, numbers: numbers, removesFirst: removesFirst, isHeld: isHeld)
                            XCTAssertEqual(books, Array(repeating: deed == .listened ? 1 : 0, count: 3), what)
                        }
                    }
                }
            }
        }
    }

    /// Has the second of three devices remove an audiobook and the third do `deed` with it, neither having heard of the
    /// other. The first one, whose clock is `ahead`, was the last to name the bookmark and to listen. Returns how many books
    /// each device has once all have heard of everything.
    private func removeABook(
        whileElsewhere deed: UnawareOfTheRemoval, clockAhead ahead: TimeInterval, numbers: [Int], removesFirst: Bool, isHeld: Bool
    ) async throws -> [Int] {
        var book = SyncTestFixtures.book(id: SyncTestFixtures.id(3), title: "The Mill, read aloud", format: .audio)
        book.bookmarks = [Bookmark(
            id: SyncTestFixtures.id(21), number: 1, chapterIndex: 0, characterOffset: 900, label: "Race", dateCreated: Date(timeIntervalSince1970: 100)
        )]
        let library = SyncTestFixtures.library(books: [book]), root = try makeSandboxDirectory("sync-removed-and-edited")
        /// `time` on the clock of the device `index`.
        func clock(_ index: Int, _ time: TimeInterval) -> TimeInterval { index == 0 ? time + ahead : time }
        var devices = try numbers.enumerated().map {
            try SyncHistory.Device($0.element, root: root, library: library, time: clock($0.offset, 1_000))
        }
        guard devices.count == 3 else { XCTFail("The history needs three devices"); return [] }
        /// A title that the first device read from the file, as a TextMouth before 0.6.13 dated it: the last word on the book.
        let named = deed != .readAnew ? [] : [SyncTestFixtures.entry(
            .book(book.id, .title), .string("The Mill, read aloud (1)"), wall: Int64(clock(0, 1_120) * 1_000), device: devices[0].identity.name
        )]
        /// Every device takes what all the others have sent, at `time`.
        func meet(at time: TimeInterval) async throws {
            for index in devices.indices {
                let sent = named + devices.indices.filter { $0 != index }.flatMap { devices[$0].entries }
                try await devices[index].receive(sent, time: clock(index, time))
            }
        }
        /// Changes the book on the device `index` at `time`, and records it.
        func change(_ index: Int, at time: TimeInterval, _ body: (inout Book) -> Void) async throws {
            try devices[index].reopen(clock(index, time))
            try await devices[index].record()
            devices[index].library.edit(book.id, body)
            try await devices[index].record()
        }
        /// The listener's place at `offset`, left at `time` on the clock of the device `index`.
        func place(_ offset: Int, _ index: Int, _ time: TimeInterval) -> ReadingPosition {
            var place = ReadingPosition(characterOffset: offset)
            place.lastUpdated = Date(timeIntervalSince1970: clock(index, time))
            return place
        }
        for index in devices.indices { try await devices[index].record() }
        // Without its file's entry, no device would be offered the book that a listener brings back.
        try await devices[0].engine.recordContent(SyncTestFixtures.content(of: book), for: book.id, joining: true)
        try await meet(at: 1_050)
        // Both in one record, as where someone names a bookmark while the book plays.
        let listening = place(800, 0, 1_100)
        try await change(0, at: 1_100) { row in
            guard let first = row.bookmarks.indices.first else { XCTFail("Missing bookmark before listening"); return }
            row.bookmarks[first].label = "Sluice"
            row.readingPosition = listening
        }
        for time: TimeInterval in [1_150, 1_160] { try await meet(at: time) }

        /// The second device removes the book. Model a receipt that survived a held batch by putting the
        /// hold on disk, so the same three devices test both ways of sending a removal.
        func remove() async throws {
            let second = try XCTUnwrap(devices.indices.dropFirst().first)
            try devices[second].reopen(1_200)
            try await devices[second].record()
            let files = devices[second].files
            try files.removing(book.id, at: Date(timeIntervalSince1970: 1_200)) { devices[second].library.removeBook(id: book.id) }
            let ids = try files.removalIDs()
            if isHeld {
                let device = try XCTUnwrap(files.loadDevice())
                let request = try XCTUnwrap(files.removal(XCTUnwrap(ids.first), device: device))
                try files.hold(request)
            }
            let engine = devices[second].engine, rows = devices[second].library
            let result = try await engine.record(library: rows, removalIDs: ids)
            XCTAssertEqual(result.heldKeys, isHeld ? [.book(book.id, .presence)] : [])
            if isHeld {
                let confirmed = try await engine.record(library: rows, removalIDs: ids, confirming: result.heldKeys)
                XCTAssertTrue(confirmed.heldKeys.isEmpty)
            }
        }
        /// What the third device does, with one record each time.
        func act() async throws {
            let start: TimeInterval = removesFirst ? 1_300 : 1_170
            switch deed {
            case .edited, .editedThreeTimes:
                for edit in 0..<(deed == .edited ? 1 : 3) {
                    try await change(2, at: start + Double(edit)) { row in
                        guard let first = row.bookmarks.indices.first else { XCTFail("Missing bookmark before an edit"); return }
                        row.bookmarks[first].characterOffset -= 50
                        row.readingPosition?.characterOffset -= 50
                        if let moved = row.readingPosition?.dateOnceMoved { row.readingPosition?.lastUpdated = moved }
                    }
                }
            case .readAnew: try await change(2, at: start) { $0.title = "The Mill" }
            case .listened:
                for save in 0..<10 {
                    let time = start + 30 * Double(save), read = place(1_000 + save, 2, time)
                    try await change(2, at: time) { $0.readingPosition = read }
                }
            }
        }
        if removesFirst { try await remove(); try await act() } else { try await act(); try await remove() }
        for time: TimeInterval in [1_700, 1_710, 1_720] { try await meet(at: time) }
        return devices.map(\.library.books.count)
    }
}

// MARK: - Clocks that differ

extension SyncMergePropertyTests {
    /// Two devices whose clocks differ, by up to three days, change the same things of a book in turn, each once it has
    /// heard of the other's change. Every change then stands on both: none is undone by the one before it, whose stamp may
    /// be the later (a device doesn't follow a clock more than a day ahead). The bookmark that comes back after its removal
    /// is one whose note was open on the first device while the second deleted it (B214).
    func testAChangeStandsWhateverTheClocksSay() async throws {
        let bookID = SyncTestFixtures.id(3)
        let sluice = Bookmark(id: SyncTestFixtures.id(21), number: 1, chapterIndex: 0, characterOffset: 500, label: "Sluice")
        let wheel = SkippedHeading(Heading(level: 2, text: "The Wheel", chapterIndex: 1, characterOffset: 0))
        let stones = SkippedHeading(Heading(level: 2, text: "The Stones", chapterIndex: 2, characterOffset: 0))
        let changes: [(inout Book) -> Void] = [
            { $0.title = "The Old Mill"; $0.bookmarks = [sluice]; $0.setSkippedHeadings([wheel]) },
            { $0.title = "The Mill"; $0.bookmarks[0].label = "Weir"; $0.setSkippedHeadings([wheel, stones]) },
            { $0.localWPM = 300; $0.bookmarks[0].label = "Sluice"; $0.setSkippedHeadings([stones]) },
            { $0.localWPM = nil; $0.bookmarks = []; $0.setSkippedHeadings(nil) },
            { $0.localWPM = 300; $0.bookmarks = [sluice]; $0.setSkippedHeadings([wheel]) },
        ]
        /// What `device` holds of all that, and its place.
        func state(of device: SyncHistory.Device) -> [String] {
            guard let book = device.library.books.first else { return [] }
            return [
                book.title, "\(book.localWPM ?? 0) words a minute", "at \(book.readingPosition?.characterOffset ?? -1)",
            ] + book.bookmarks.map(\.label) + (book.skippedHeadings ?? []).map(\.label)
        }
        let day: TimeInterval = 86_400
        for ahead in [-3 * day, -180, 0, 180, 3 * day] {
            for first in 0...1 {
                let library = SyncTestFixtures.library(books: [SyncTestFixtures.book(id: bookID, title: "Mill")])
                let root = try makeSandboxDirectory("sync-clocks-\(first)")
                var time: TimeInterval = 10_000_000
                /// The time on the clock of the device `index`: the second one's is `ahead`.
                func clock(_ index: Int) -> TimeInterval { index == 1 ? time + ahead : time }
                var devices = try [0, 1].map { try SyncHistory.Device($0 + 1, root: root, library: library, time: clock($0)) }
                /// The devices take what the other has, in this order.
                func sync(_ order: [Int]) async throws {
                    for index in order {
                        time += 5
                        try await devices[index].receive(devices[1 - index].entries, time: clock(index))
                    }
                }
                for index in 0...1 { try await devices[index].record() }
                try await sync([0, 1])
                for (step, change) in changes.enumerated() {
                    let one = (first + step) % 2
                    time += 60
                    // The app runs already as the listener makes the change, and records it at once.
                    try devices[one].reopen(clock(one))
                    try await devices[one].record()
                    devices[one].library.edit(bookID) { book in
                        change(&book)
                        book.readingPosition = ReadingPosition(characterOffset: 100 * (step + 1))
                        book.readingPosition?.lastUpdated = Date(timeIntervalSince1970: clock(one))
                    }
                    try await devices[one].record()
                    let wanted = state(of: devices[one])
                    try await sync([1 - one, one])
                    for device in devices {
                        XCTAssertEqual(state(of: device), wanted, "\(Int(ahead)) s ahead, device \(first) first, change \(step)")
                    }
                }
            }
        }
    }
}
