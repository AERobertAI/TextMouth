import os
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Two devices over one stand-in cloud folder, the test choosing when files travel (FR43, section 11).
/// Each is a real engine with its own files; the drive is the one the test controls.
struct SyncTwoDevices {
    /// A device: its engine and its own files.
    struct Device {
        var engine: SyncEngine
        var files: SyncLocalFiles
        var identity: SyncDeviceIdentity
    }

    let drive: SyncTestDrive
    let folder: SyncFolder
    var mac: Device
    var phone: Device
    /// The sandbox the devices' files are in.
    let sandbox: URL

    /// Two devices in a new sandbox.
    init(sandbox: URL) throws {
        self.sandbox = sandbox
        drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        folder = SyncFolder(root: drive.root, access: drive)
        func make(_ name: String, _ install: String) throws -> Device {
            let files = SyncLocalFiles(root: sandbox.appendingPathComponent(name, isDirectory: true))
            let identity = SyncDeviceIdentity(name: name, platform: "test", appVersion: "0.6.0", installID: install)
            return Device(engine: try SyncEngine(local: files, identity: identity), files: files, identity: identity)
        }
        mac = try make("Mac", "install-mac")
        phone = try make("iPhone", "install-phone")
    }

    /// Starts `device` again from its own files, as after a quit or a crash.
    mutating func restart(_ keyPath: WritableKeyPath<SyncTwoDevices, Device>) throws {
        let old = self[keyPath: keyPath]
        self[keyPath: keyPath].engine = try SyncEngine(local: old.files, identity: old.identity)
    }

    /// One whole sync of `engine`'s device while it holds `library`, as `SyncCenter` and the library go about one: it
    /// records, reads the other devices' files, records again, and puts the merge in the library (`SyncRowMerge`).
    /// - Parameters:
    ///   - voices: the voices the device has; nil counts every voice as there.
    ///   - open: the books open in a reader, whose removal waits.
    ///   - unsaved: what can't be saved. Without the library's index none of the merge lands.
    ///   - meanwhile: what the listener changes while the merge is applied.
    /// - Returns: the library the device then holds, and how much its next record sent. That is what the listener
    ///   changed meanwhile, or else nothing: whatever more it sent was something that had just arrived.
    func sync(
        _ engine: SyncEngine, holding library: Library, voices: Set<String>? = nil, open: Set<UUID> = [],
        unsaved: SyncUnsavedRecords = SyncUnsavedRecords(), meanwhile: (inout Library) -> Void = { _ in }
    ) async throws -> (library: Library, sentBack: Int) {
        try await engine.record(library: library, unsaved: unsaved)
        _ = try await engine.exchange(in: folder)
        try await engine.record(library: library, unsaved: unsaved)
        let application = await engine.application(for: library, voices: voices)
        let added = application.booksToAdd.map(\.book)
        var current = library
        meanwhile(&current)
        current = SyncRowMerge.folderMoves(applying: application, start: library, current: current, added: added).library
        let merge = SyncRowMerge.make(applying: application, start: library, current: current, added: added)
        var merged = merge.library
        for book in application.booksToRemove where !open.contains(book) { merged.removeBook(id: book) }
        let keys = merge.appliedKeys(of: application, failed: open.intersection(application.booksToRemove))
        try await engine.didApply(application, keys: unsaved.index ? [] : keys)
        try await engine.settleLaunch(library: merged)
        let sentBack = try await engine.record(library: merged, unsaved: unsaved).recorded
        return (merged, sentBack)
    }
}

/// What two devices tell each other (FR43, section 11): changes made on both while apart meet in one
/// state, in whatever order the cloud delivers the files.
final class SyncTwoDeviceTests: XCTestCase {
    /// Two books' ids.
    private let first = UUID()
    private let second = UUID()

    /// Both devices change while offline from each other; once they meet they hold the same state.
    func testChangesMadeApartMeetInOneState() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices"))
        try await world.mac.engine.recordKeep(true, for: [first])
        try await world.phone.engine.recordKeep(true, for: [second])
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let onMac = await world.mac.engine.keptBookIDs()
        let onPhone = await world.phone.engine.keptBookIDs()
        XCTAssertEqual(onMac, [first, second])
        XCTAssertEqual(onPhone, onMac)
    }

    /// The cloud delivers a later file before an earlier one: nothing is skipped, and the cursor waits.
    func testFilesArrivingOutOfOrderAreNeverSkipped() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-order"))
        let macID = await world.mac.engine.deviceID
        for book in [first, second, UUID()] { try await world.mac.engine.recordKeep(true, for: [book]) }
        _ = try await world.mac.engine.exchange(in: world.folder)
        // The snapshot and the first two files are late; the last change file is already there.
        for seq in 1...2 { world.drive.setNotDownloaded(SyncNames.changeFile(seq: seq, kind: .changes)) }
        world.drive.setNotDownloaded(SyncNames.changeFile(seq: 4, kind: .snapshot))
        let early = try await world.phone.engine.exchange(in: world.folder)
        XCTAssertEqual(early.read.cursors.merged[macID] ?? 0, 0)
        let before = await world.phone.engine.keptBookIDs()
        XCTAssertTrue(before.isEmpty)

        for seq in 1...2 { world.drive.setNotDownloaded(SyncNames.changeFile(seq: seq, kind: .changes), false) }
        world.drive.setNotDownloaded(SyncNames.changeFile(seq: 4, kind: .snapshot), false)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let kept = await world.phone.engine.keptBookIDs()
        XCTAssertEqual(kept.count, 3)
    }

    // MARK: What arrives is never sent back

    /// A book's own voice stays where it was chosen when the book reaches a device without that voice: the
    /// device leaves its copy without one, and doesn't take that for a choice made there.
    func testABookKeepsItsVoiceWhenAnotherDeviceLacksIt() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-voice"))
        var book = SyncTestFixtures.book(title: "Tide Tables")
        book.localVoiceID = "only on the Mac"
        let onMac = SyncTestFixtures.library(books: [book])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)

        let phone = try await world.sync(world.phone.engine, holding: Library(), voices: ["only on the iPhone"])
        XCTAssertEqual(phone.library.books.map(\.id), [book.id])
        XCTAssertNil(phone.library.books.first?.localVoiceID)
        XCTAssertEqual(phone.sentBack, 0)

        _ = try await world.sync(world.phone.engine, holding: phone.library, voices: ["only on the iPhone"])
        let mac = try await world.sync(world.mac.engine, holding: onMac)
        XCTAssertEqual(mac.library.books.first?.localVoiceID, "only on the Mac")
        // A voice the iPhone does have is still a choice, which the Mac takes.
        var chosen = phone.library
        chosen.edit(book.id) { $0.localVoiceID = "only on the iPhone" }
        _ = try await world.sync(world.phone.engine, holding: chosen, voices: ["only on the iPhone"])
        let after = try await world.sync(world.mac.engine, holding: mac.library)
        XCTAssertEqual(after.library.books.first?.localVoiceID, "only on the iPhone")
    }

    /// The Mac's library.json is lost while its sync is off, and its library is made again from the disk, without a Reading
    /// List and with new IDs for the folders. When it joins the store again, nothing of that reaches the iPhone, where the
    /// listener went on meanwhile: the Mac takes the list and the places from there, and a feed is in its folder on both
    /// (FU132). The Mac's own new book and folder go out.
    func testALibraryMadeAgainWithoutSyncPassesNoLossOn() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("rejoin-after-loss"))
        let radio = BookFolder(name: "Radio")
        let books = ["One", "Two", "Three"].map { SyncTestFixtures.book(title: $0, folderPath: radio.fullPath) }
        let feed = Feed(
            feedURL: try XCTUnwrap(URL(string: "https://example.com/rejoin")), folderID: radio.id,
            subscribedDate: Date(timeIntervalSince1970: 1)
        )
        var mac = SyncTestFixtures.library(books: books, folders: [radio])
        mac.readingList = ReadingList(bookIDs: books.map(\.id), continuation: .stop)
        try await world.mac.engine.record(library: mac, feeds: [feed])
        for book in books {
            try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        }
        _ = try await world.sync(world.mac.engine, holding: mac)
        var phone = try await world.sync(world.phone.engine, holding: Library()).library

        let first = try XCTUnwrap(books.first), third = try XCTUnwrap(books.last)
        phone.edit(third.id) { $0.folderPath = "" }
        phone.readingList.remove([first.id])
        phone = try await world.sync(world.phone.engine, holding: phone).library
        let new = SyncTestFixtures.book(title: "Four", folderPath: "Essays")
        mac.books.append(new)
        mac.folders = [BookFolder(name: "Essays"), BookFolder(name: radio.name)]
        mac.readingList = ReadingList()
        try world.mac.files.forgetLibrary()
        try world.restart(\.mac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: new), for: new.id)
        mac = try await world.sync(world.mac.engine, holding: mac).library
        phone = try await world.sync(world.phone.engine, holding: phone).library

        for (device, library) in [(world.mac, mac), (world.phone, phone)] {
            XCTAssertEqual(library.readingList.bookIDs, books.dropFirst().map(\.id), device.identity.name)
            XCTAssertEqual(library.readingList.continuation, .stop, device.identity.name)
            // A duplicate is a failure to report, even when both copies landed in the same folder.
            XCTAssertEqual(
                Dictionary(grouping: library.books, by: \.title).mapValues { $0.map(\.folderPath) },
                ["One": ["Radio"], "Two": ["Radio"], "Three": [""], "Four": ["Essays"]], device.identity.name
            )
            XCTAssertEqual(library.folders.map(\.fullPath).sorted(), ["Essays", "Radio"], device.identity.name)
            let merge = await device.engine.application(for: library, feeds: [feed], voices: nil)
            let folderID = merge.feeds.feedsToChange.first?.folderID ?? feed.folderID
            XCTAssertEqual(library.folders.first { $0.id == folderID }?.fullPath, "Radio", device.identity.name)
        }
    }

    /// However the listener went on with the iPhone, and whatever books the Mac got and lost meanwhile: once the Mac has
    /// joined again, both have all that the iPhone had, and the Mac's new books (FU132).
    func testALibraryMadeAgainWithoutSyncTakesNothingFromTheOthers() async throws {
        let paths = ["", "Atlas", "Boats", "Atlas/Cliffs"]
        /// The folders, with IDs of their own each time, as they are made again from the disk.
        func folders() -> [BookFolder] { [BookFolder(name: "Atlas"), BookFolder(name: "Boats"), BookFolder(name: "Cliffs", parentPath: "Atlas")] }
        /// What the listener would notice of `library`.
        func state(_ library: Library) -> [String] {
            library.books.map { "\($0.title) in \($0.folderPath) at \($0.readingPosition?.characterOffset ?? 0)" }.sorted()
                + library.folders.map(\.fullPath).sorted() + library.readingList.bookIDs.map(\.uuidString)
                + ["\(library.readingList.continuation)"]
        }
        for seed in 1...30 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("rejoin-random-\(seed)"))
            /// Books of these numbers, each in some folder.
            func books(_ numbers: ClosedRange<Int>) -> [Book] {
                numbers.map { SyncTestFixtures.book(title: "Book \($0)", folderPath: paths.randomElement(using: &random) ?? "") }
            }
            let old = books(1...6), new = books(7...8)
            var mac = SyncTestFixtures.library(books: old, folders: folders())
            mac.readingList = ReadingList(bookIDs: old.map(\.id).shuffled(using: &random).dropLast(2), continuation: .stop)
            try await world.mac.engine.record(library: mac)
            for book in old { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
            mac = try await world.sync(world.mac.engine, holding: mac).library
            var phone = try await world.sync(world.phone.engine, holding: Library()).library

            for step in 1...Int.random(in: 1...5, using: &random) {
                guard let id = phone.books.randomElement(using: &random)?.id else { break }
                let path = paths.randomElement(using: &random) ?? ""
                switch Int.random(in: 0...3, using: &random) {
                case 0: phone.edit(id) { $0.folderPath = path }
                case 1: phone.readingList.remove([id])
                case 2:
                    phone.edit(id) {
                        $0.readingPosition = ReadingPosition(characterOffset: step)
                        $0.readingPosition?.lastUpdated = Date(timeIntervalSince1970: Double(step))
                    }
                default: phone.removeBook(id: id)
                }
                phone = try await world.sync(world.phone.engine, holding: phone).library
            }
            var expected = phone
            expected.books += new

            mac.folders = folders()
            mac.readingList = ReadingList()
            for book in old where Int.random(in: 0...4, using: &random) == 0 { mac.removeBook(id: book.id) }
            mac.books += new
            try world.mac.files.forgetLibrary()
            try world.restart(\.mac)
            for book in new { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
            for _ in 1...2 {
                mac = try await world.sync(world.mac.engine, holding: mac).library
                phone = try await world.sync(world.phone.engine, holding: phone).library
            }
            XCTAssertEqual(state(phone), state(expected), "the iPhone, seed \(seed)")
            XCTAssertEqual(state(mac), state(expected), "the Mac, seed \(seed)")
        }
    }

    /// A folder's automatic landing never answers a book deletion (B133).
    /// Exercise both delivery orders, including a restart before the second record.
    func testDeletingAFolderCannotReviveItsRemovedBook() async throws {
        for phoneFirst in [true, false] {
            var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("folder-removal-\(phoneFirst)"))
            let parent = BookFolder(name: "News"), folder = BookFolder(name: "May", parentPath: parent.fullPath)
            let gone = SyncTestFixtures.book(title: "One", folderPath: folder.fullPath)
            let kept = SyncTestFixtures.book(title: "Two", folderPath: folder.fullPath)
            let moved = SyncTestFixtures.book(title: "Three", folderPath: folder.fullPath)
            var mac = SyncTestFixtures.library(books: [gone, kept, moved], folders: [parent, folder])
            try await world.mac.engine.record(library: mac)
            for book in mac.books {
                try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
            }
            _ = try await world.sync(world.mac.engine, holding: mac)
            var phone = try await world.sync(world.phone.engine, holding: Library()).library
            XCTAssertEqual(phone.books.count, 3)
            mac.removeBook(id: gone.id)
            try await world.mac.engine.record(library: mac)
            try phone.removeFolderThrowing(id: folder.id, movingContentsTo: parent.fullPath)
            phone.edit(moved.id) { $0.folderPath = "" }
            try await world.phone.engine.record(library: phone)
            try world.restart(\.phone)
            try await world.phone.engine.record(library: phone)
            let original = await world.phone.engine.entry(for: .book(gone.id, .folder))
            XCTAssertEqual(original?.value, SyncValueCoding.id(folder.id))
            _ = try await (phoneFirst ? world.phone.engine : world.mac.engine).exchange(in: world.folder)
            mac = try await world.sync(world.mac.engine, holding: mac).library
            phone = try await world.sync(world.phone.engine, holding: phone).library
            mac = try await world.sync(world.mac.engine, holding: mac).library
            for library in [mac, phone] {
                XCTAssertEqual(Set(library.books.map(\.id)), [kept.id, moved.id])
                XCTAssertEqual(library.books.first { $0.id == kept.id }?.folderPath, parent.fullPath)
                XCTAssertEqual(library.books.first { $0.id == moved.id }?.folderPath, "")
            }
        }
    }

    /// The launch hold does not know why the folder is gone. It must
    /// neither delete that folder elsewhere nor publish a fresh book move.
    func testQuitBeforeRecordingFolderDeletionDoesNotReviveABook() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("quit-after-folder-removal"))
        let shelf = BookFolder(name: "Issues")
        let gone = SyncTestFixtures.book(folderPath: shelf.fullPath)
        var mac = SyncTestFixtures.library(books: [gone], folders: [shelf])
        try await world.mac.engine.record(library: mac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: gone), for: gone.id)
        _ = try await world.mac.engine.exchange(in: world.folder)
        var phone = try await world.sync(world.phone.engine, holding: Library()).library
        try phone.removeFolderThrowing(id: shelf.id)
        try world.restart(\.phone)
        mac.removeBook(id: gone.id)
        try await world.mac.engine.record(library: mac)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let first = try await world.phone.engine.record(library: phone)
        XCTAssertEqual(first.recorded, 0)
        let merged = try await world.sync(world.phone.engine, holding: phone)
        XCTAssertTrue(merged.library.books.isEmpty)
        XCTAssertEqual(merged.library.folders.map(\.id), [shelf.id])
    }

    /// A folder deleted on one device takes what the other put in it meanwhile to the folder above. Neither
    /// device sends that landing as a move made there: sent, it was the folder's latest change, and brought
    /// back a subfolder a person had deleted.
    func testWhatLandsWhenItsFolderIsDeletedIsNotSentAsAMove() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-landing"))
        let talks = BookFolder(name: "Talks")
        let shared = SyncTestFixtures.library(folders: [talks])
        _ = try await world.sync(world.mac.engine, holding: shared)
        let onPhone = try await world.sync(world.phone.engine, holding: Library()).library
        XCTAssertEqual(onPhone.folders.map(\.id), [talks.id])

        // The Mac makes a folder in Talks, with a book, and sends them; then it deletes the folder, which waits to be sent.
        let news = BookFolder(name: "News", parentPath: talks.fullPath)
        let book = SyncTestFixtures.book(folderPath: talks.fullPath)
        var onMac = shared
        onMac.folders.append(news)
        onMac.books = [book]
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        onMac.folders.removeAll { $0.id == news.id }
        try await world.mac.engine.record(library: onMac)

        // The iPhone deletes Talks before it has heard of either: they land at the top level there.
        var phone = onPhone
        phone.folders = []
        let landed = try await world.sync(world.phone.engine, holding: phone)
        XCTAssertEqual(landed.library.folders.map(\.fullPath), ["News"])
        XCTAssertEqual(landed.library.books.map(\.folderPath), [""])
        XCTAssertEqual(landed.sentBack, 0)
        _ = try await world.sync(world.phone.engine, holding: landed.library)

        // The Mac then has neither folder, and its book is at the top level there too.
        let mac = try await world.sync(world.mac.engine, holding: onMac)
        XCTAssertEqual(mac.library.folders, [])
        XCTAssertEqual(mac.library.books.map(\.folderPath), [""])
        XCTAssertEqual(mac.sentBack, 0)
        let entry = await world.mac.engine.entry(for: .book(book.id, .folder))
        XCTAssertEqual(entry?.value, SyncValueCoding.id(talks.id), "what the person last chose stands")
    }

    /// The iPhone saves its library with a merge in it, and TextMouth stops before the sync's own record takes that, as
    /// when it is closed while books download. At the next start nothing of the merge is sent as a change made on the
    /// iPhone; a change the listener did make there is.
    func testAMergeIsNotSentBackAfterAStopBeforeTheBaselineHasIt() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-stopped-apply"))
        let talks = BookFolder(name: "Talks")
        let known = SyncTestFixtures.book(title: "Tide Tables", folderPath: talks.fullPath), other = SyncTestFixtures.book(title: "Harbor Signals")
        let back = SyncTestFixtures.book(title: "Fog Bells")
        var onMac = SyncTestFixtures.library(books: [known, other, back], folders: [talks])
        onMac.readingList = ReadingList(bookIDs: [known.id, other.id])
        try await world.mac.engine.record(library: onMac)
        for book in onMac.books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        var shared = try await world.sync(world.phone.engine, holding: Library()).library
        shared.removeBook(id: back.id)
        try await world.phone.engine.record(library: shared)

        // On the Mac: another title, another order, a folder deleted, and a new book with a voice the iPhone lacks. The
        // book just deleted on the iPhone gets that voice too, which brings it back there.
        var new = SyncTestFixtures.book(title: "Signal Flags")
        new.localVoiceID = "only on the Mac"
        onMac.books[2].localVoiceID = "only on the Mac"
        onMac.books[0].title = "Tide Tables, Revised"
        onMac.books[0].folderPath = ""
        onMac.folders = []
        onMac.books.append(new)
        onMac.readingList = ReadingList(bookIDs: [other.id, new.id, known.id])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: new), for: new.id)
        _ = try await world.mac.engine.exchange(in: world.folder)

        _ = try await world.phone.engine.exchange(in: world.folder)
        let application = await world.phone.engine.application(for: shared, voices: ["only on the iPhone"])
        var merged = application.library
        merged.books += application.booksToAdd.map(\.book)
        XCTAssertEqual(merged.readingList.bookIDs, onMac.readingList.bookIDs)
        XCTAssertEqual(Set(merged.books.map(\.id)), Set(onMac.books.map(\.id)))
        try world.restart(\.phone)
        merged.edit(other.id) { $0.author = "Changed on the iPhone" }
        let sent = try await world.phone.engine.record(library: merged)
        XCTAssertEqual(sent.recorded, 1, "the author alone")
        let again = try await world.phone.engine.record(library: merged)
        XCTAssertEqual(again.recorded, 0)

        _ = try await world.sync(world.phone.engine, holding: merged, voices: ["only on the iPhone"])
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        for book in [new, back] { XCTAssertEqual(mac.books.first { $0.id == book.id }?.localVoiceID, "only on the Mac", book.title) }
        XCTAssertEqual(mac.books.first { $0.id == other.id }?.author, "Changed on the iPhone")
        XCTAssertEqual(mac.readingList, onMac.readingList)
        XCTAssertEqual(mac.folders, [])
    }

    /// A merge that is in the iPhone's library, which then can't be saved, is not sent as changes made there; nor is
    /// the older library that the next start reads, which would undo the Mac's change.
    func testAMergeThatCouldNotBeSavedIsNeverSentEitherWay() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-unsaved-apply"))
        let book = SyncTestFixtures.book(title: "Tide Tables")
        var onMac = SyncTestFixtures.library(books: [book])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let shared = try await world.sync(world.phone.engine, holding: Library()).library
        onMac.books[0].title = "Tide Tables, Revised"
        _ = try await world.sync(world.mac.engine, holding: onMac)

        _ = try await world.phone.engine.exchange(in: world.folder)
        let application = await world.phone.engine.application(for: shared, voices: nil)
        XCTAssertEqual(application.library.books.map(\.title), ["Tide Tables, Revised"])
        try await world.phone.engine.didApply(application, keys: [])
        for _ in 0..<2 {
            let sent = try await world.phone.engine.record(library: application.library, unsaved: .init(index: true, books: [book.id]))
            XCTAssertEqual(sent.recorded, 0)
        }
        try world.restart(\.phone)
        let sent = try await world.phone.engine.record(library: shared)
        XCTAssertEqual(sent.recorded, 0)
        let phone = try await world.sync(world.phone.engine, holding: shared)
        XCTAssertEqual(phone.library.books.map(\.title), ["Tide Tables, Revised"])
    }

    /// A library whose baseline was lost gives way to the store, also with an author just typed. The store's author goes out
    /// from here neither as one typed now, over the one typed on the Mac meanwhile, nor after a start that lost the baseline
    /// of the merge.
    func testAnAuthorTheStorePutOverATypedOneIsNotSentAsTyped() async throws {
        for losesBaseline in [false, true] {
            var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-typed-author-\(losesBaseline)"))
            let book = SyncTestFixtures.book(title: "Tide Tables", author: "From the File")
            let saved = SyncTestFixtures.library(books: [book])
            var onMac = try await world.sync(world.mac.engine, holding: saved).library
            _ = try await world.sync(world.phone.engine, holding: saved)
            try FileManager.default.removeItem(at: world.phone.files.baselineURL)
            try world.restart(\.phone)
            var onPhone = typing("Typed Before", as: book.id, in: saved)
            try await world.phone.engine.record(library: onPhone)
            let recorded = world.phone.files.loadBaseline()
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
            XCTAssertEqual(onPhone.books.first?.author, "From the File")
            onMac = typing("Typed on the Mac", as: book.id, in: onMac)
            try await world.mac.engine.record(library: onMac)
            if losesBaseline {
                try world.phone.files.saveBaseline(recorded)
                try world.restart(\.phone)
            }
            let sent = try await world.phone.engine.record(library: onPhone).recorded
            XCTAssertEqual(sent, 0, "the iPhone has nothing new, baseline lost: \(losesBaseline)")
            onMac = try await world.sync(world.mac.engine, holding: onMac).library
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
            XCTAssertEqual([onMac, onPhone].map { $0.books.first?.author }, ["Typed on the Mac", "Typed on the Mac"])
        }
    }

    /// `library` once a person typed `name` as the author of the book `id`.
    private func typing(_ name: String, as id: UUID, in library: Library) -> Library {
        var library = library
        library.edit(id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [.author: $0.author], saved: [.author: name])) }
        return library
    }

    /// The Mac read two authors in a book's file, and the iPhone's typed one stood alone. Typed over on the Mac too, just as it
    /// lost its baseline, the file's second author stands beside the iPhone's there, and has to on the iPhone.
    func testAFilesAuthorBesideATypedOneReachesTheDeviceWhereThatStoodAlone() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-typed-credit"))
        let book = SyncTestFixtures.book(title: "Tide Tables", author: "From the File")
        var onMac = SyncTestFixtures.library(books: [book])
        var onPhone = typing("Typed on the iPhone", as: book.id, in: onMac)
        onMac.edit(book.id) { $0.details.authors = ["From the File", "Nadia Sato"] }
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        XCTAssertEqual(onPhone.books.first?.authorNames, ["Typed on the iPhone"])
        try FileManager.default.removeItem(at: world.mac.files.baselineURL)
        try world.restart(\.mac)
        onMac = typing("Typed on the Mac", as: book.id, in: onMac)
        for _ in 0..<2 {
            onMac = try await world.sync(world.mac.engine, holding: onMac).library
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        }
        let credit = ["Typed on the iPhone", "Nadia Sato"]
        XCTAssertEqual([onMac, onPhone].map { $0.books.first?.authorNames }, [credit, credit])
        let sent = try await world.mac.engine.record(library: onMac).recorded
        XCTAssertEqual(sent, 0, "once is enough")
    }

    /// Neither the Mac's library nor the book's own record can be saved after three merges in a row. What they brought is in
    /// memory all the same, and stays the iPhone's: the bookmark removed there goes here too, and the title typed there
    /// follows (B379). What the listener changes here meanwhile is theirs, though the library's file has it so already.
    /// That file, read at a start or in between, has nothing to send either.
    func testWhatUnsavedMergesBroughtIsNotSentAsMadeHere() async throws {
        /// What comes between the failed saves and the one that succeeds.
        enum Between: CaseIterable { case removal, start, readingAgain }
        let quote = Bookmark(number: 1, chapterIndex: 0, characterOffset: 40)
        let name = Bookmark(number: 2, chapterIndex: 0, characterOffset: 80)
        var book = SyncTestFixtures.book(title: "First Edition")
        book.markEditedByHand([.title])
        let saved = SyncTestFixtures.library(books: [book])
        for between in Between.allCases {
            var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-unsaved-merges-\(between)"))
            /// Checks that `library` holds the book as named, with these bookmarks and no others.
            func check(_ library: Library, title: String, bookmarks: [Bookmark]) {
                XCTAssertEqual(library.books.map(\.title), [title], "\(between)")
                XCTAssertEqual(Set(library.books.flatMap(\.bookmarks).map(\.id)), Set(bookmarks.map(\.id)), "\(between)")
            }
            var onMac = try await world.sync(world.mac.engine, holding: saved).library
            var onPhone = try await world.sync(world.phone.engine, holding: saved).library
            for (title, bookmarks) in [("Second Edition", [quote, name]), ("Third Edition", [name]), ("Fourth Edition", [name])] {
                onPhone.edit(book.id) { ($0.title, $0.bookmarks) = (title, bookmarks) }
                onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
                let mac = try await world.sync(world.mac.engine, holding: onMac, unsaved: .init(index: true, books: [book.id]))
                check(mac.library, title: title, bookmarks: bookmarks)
                XCTAssertEqual(mac.sentBack, 0)
                onMac = mac.library
            }
            if between == .removal {
                onMac.edit(book.id) { $0.bookmarks = [] }
            } else {
                if between == .start { try world.restart(\.mac) }
                onMac = saved
                let read = try await world.mac.engine.record(library: saved, readAgain: between == .readingAgain)
                XCTAssertEqual(read.recorded, 0, "\(between)")
            }
            let left = between == .removal ? [] : [name]
            let mac = try await world.sync(world.mac.engine, holding: onMac).library
            check(mac, title: "Fourth Edition", bookmarks: left)
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
            check(onPhone, title: "Fourth Edition", bookmarks: left)

            // Saved at last, the library has nothing to send at the next start, whatever has come since.
            onPhone.edit(book.id) { $0.title = "Fifth Edition" }
            _ = try await world.sync(world.phone.engine, holding: onPhone)
            _ = try await world.mac.engine.exchange(in: world.folder)
            try world.restart(\.mac)
            let start = try await world.mac.engine.record(library: mac)
            XCTAssertEqual(start.recorded, 0, "\(between)")
        }
    }

    /// A merge that couldn't be saved brought a book, and the listener removes it before the next recording, as while other
    /// books download. The removal goes to the other device, and the next merge doesn't bring the book again (B379).
    func testABookThatAnUnsavedMergeBroughtIsRemovedForGood() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-unsaved-arrival"))
        let phone = world.phone, kept = SyncTestFixtures.book(title: "Tide Tables"), new = SyncTestFixtures.book(title: "Harbor Signals")
        let before = SyncTestFixtures.library(books: [kept]), both = SyncTestFixtures.library(books: [kept, new])
        try await world.mac.engine.record(library: both)
        for book in both.books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await phone.engine.record(library: before, removalIDs: [])
        _ = try await phone.engine.exchange(in: world.folder)
        let merge = await phone.engine.application(for: before, voices: nil)
        XCTAssertEqual(merge.addedBookIDs, [new.id])
        try await phone.engine.didApply(merge, keys: [])

        try phone.files.removing(new.id, at: Date()) {}
        try await phone.engine.record(library: before, removalIDs: phone.files.removalIDs())
        _ = try await phone.engine.exchange(in: world.folder)
        let next = await phone.engine.application(for: before, voices: nil)
        XCTAssertEqual(next.addedBookIDs, [])
        let mac = try await world.sync(world.mac.engine, holding: both).library
        XCTAssertEqual(mac.books.map(\.title), ["Tide Tables"])
    }

    /// Two merges in a row can't be saved: the first renames a book, and the second would remove it. The next start makes the
    /// library again from the books' own records, which have the new title. That is no choice made here, and doesn't bring
    /// the book back on every device (B120, B379).
    func testWhatAnUnsavedMergeGaveABookDoesNotUndoItsRemoval() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-unsaved-removal"))
        let kept = SyncTestFixtures.book(title: "Tide Tables"), gone = SyncTestFixtures.book(title: "Harbor Signals")
        let saved = SyncTestFixtures.library(books: [kept, gone])
        var onMac = try await world.sync(world.mac.engine, holding: saved).library
        var onPhone = try await world.sync(world.phone.engine, holding: saved).library
        onPhone.edit(gone.id) {
            ($0.title, $0.bookmarks) = ("Harbor Signals, Revised", [Bookmark(number: 1, chapterIndex: 0, characterOffset: 40)])
        }
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        onMac = try await world.sync(world.mac.engine, holding: onMac, unsaved: .init(index: true)).library
        XCTAssertEqual(onMac.books.map(\.title), ["Tide Tables", "Harbor Signals, Revised"])
        onPhone.removeBook(id: gone.id)
        _ = try await world.sync(world.phone.engine, holding: onPhone)
        onMac = try await world.sync(world.mac.engine, holding: onMac, open: [gone.id], unsaved: .init(index: true)).library

        try world.restart(\.mac)
        let start = try await world.mac.engine.record(library: onMac)
        XCTAssertEqual(start.recorded, 0)
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(mac.books.map(\.title), ["Tide Tables"])
    }

    /// A second device joins with the Reading List's options as TextMouth comes, which are nobody's choice: the first
    /// device keeps the ones a person chose there before it synced, and the second takes them.
    func testAJoiningDeviceKeepsTheReadingListsOptions() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-options"))
        var onMac = Library()
        onMac.readingList.removesFinished.toggle()
        onMac.readingList.skipsFinished.toggle()
        _ = try await world.sync(world.mac.engine, holding: onMac)
        try await world.phone.engine.record(library: Library())
        for option in [SyncListOption.continuation, .skipsFinished, .removesFinished] {
            let sent = await world.phone.engine.entry(for: .readingListOption(option))
            XCTAssertNil(sent, "\(option)")
        }
        let phone = try await world.sync(world.phone.engine, holding: Library())
        XCTAssertEqual(phone.library.readingList, onMac.readingList)
        let mac = try await world.sync(world.mac.engine, holding: onMac)
        XCTAssertEqual(mac.library.readingList, onMac.readingList)
        // Chosen later, an option is sent though it is what TextMouth comes with.
        var chosen = phone.library
        chosen.readingList.removesFinished.toggle()
        _ = try await world.sync(world.phone.engine, holding: chosen)
        let after = try await world.sync(world.mac.engine, holding: onMac)
        XCTAssertEqual(after.library.readingList, chosen.readingList)
    }

    /// A folder renamed on the iPhone stays, though the Mac folded it into its own of the old name before it heard of
    /// the new one: the fold answers the old name, so the new one is later.
    func testAFoldNeverTakesAFolderRenamedMeanwhile() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-fold-rename"))
        let onMac = SyncTestFixtures.library(folders: [BookFolder(name: "Essays")])
        var onPhone = SyncTestFixtures.library(folders: [BookFolder(name: "Essays")])
        // Both synced before they made their folders, so these are dated as they are made.
        _ = try await world.sync(world.mac.engine, holding: Library())
        _ = try await world.sync(world.phone.engine, holding: Library())
        _ = try await world.sync(world.mac.engine, holding: onMac)
        try await world.phone.engine.record(library: onPhone)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)

        onPhone.folders[0].name = "Old Essays"
        try await world.phone.engine.record(library: onPhone)
        let folded = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(folded.folders.map(\.id), onMac.folders.map(\.id), "the Mac has heard of two folders of one name")

        let phone = try await world.sync(world.phone.engine, holding: onPhone)
        _ = try await world.sync(world.phone.engine, holding: phone.library)
        let mac = try await world.sync(world.mac.engine, holding: folded)
        for library in [phone.library, mac.library] {
            XCTAssertEqual(library.folders.map(\.name).sorted(), ["Essays", "Old Essays"])
        }
    }

    /// A book deleted on the iPhone for the second time stays deleted, though the Mac, which has yet to hear of that,
    /// still answers the first time with a change it had made since.
    func testABookDeletedAgainStaysDeleted() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-deleted-again"))
        let book = SyncTestFixtures.book(title: "Harbor Dues")
        var onMac = SyncTestFixtures.library(books: [book])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        _ = try await world.sync(world.phone.engine, holding: Library())

        // Deleted on the iPhone, and renamed on the Mac before that arrives: so it lives, on both.
        _ = try await world.sync(world.phone.engine, holding: Library())
        onMac.edit(book.id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.title: "Harbor Dues, Revised"])) }
        try await world.mac.engine.record(library: onMac)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let back = try await world.sync(world.phone.engine, holding: Library()).library
        XCTAssertEqual(back.books.map(\.title), ["Harbor Dues, Revised"])

        // The second deletion waits on the iPhone while the Mac takes the first.
        try await world.phone.engine.record(library: Library())
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(mac.books.map(\.id), [book.id])
        _ = try await world.sync(world.phone.engine, holding: Library())
        let after = try await world.sync(world.mac.engine, holding: mac)
        XCTAssertEqual(after.library.books, [])
    }

    /// The listener makes a folder on the iPhone while the Mac's library is being put there, so the merge's folders are
    /// left for the next sync. Each book is in its folder all the same, and nothing tells the Mac to move it.
    func testBooksAreInTheirFoldersThoughTheListenerMakesOneMeanwhile() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-folder-made-meanwhile"))
        let talks = BookFolder(name: "Talks"), evenings = BookFolder(name: "Evenings", parentPath: "Talks"), empty = BookFolder(name: "Later")
        let book = SyncTestFixtures.book(title: "Tide Tables", folderPath: evenings.fullPath)
        let onMac = SyncTestFixtures.library(books: [book], folders: [talks, evenings, empty])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)

        let own = BookFolder(name: "Radio")
        let phone = try await world.sync(world.phone.engine, holding: Library()) { $0.folders = [own] }
        XCTAssertEqual(phone.library.books.map(\.folderPath), [evenings.fullPath])
        XCTAssertEqual(Set(phone.library.folders.map(\.id)), [own.id, talks.id, evenings.id])
        XCTAssertEqual(phone.sentBack, 3, "the listener's own folder: that it is there, its name, and its parent")

        let settled = try await world.sync(world.phone.engine, holding: phone.library)
        XCTAssertEqual(Set(settled.library.folders.map(\.id)), [own.id, talks.id, evenings.id, empty.id])
        XCTAssertEqual(settled.sentBack, 0)
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(mac.books.map(\.folderPath), [evenings.fullPath])
        XCTAssertEqual(Set(mac.folders.map(\.id)), Set(settled.library.folders.map(\.id)))
    }

    /// What the listener adds to a folder, or moves into it, while a merge is applied goes along with the folder: one
    /// renamed on the Mac, one deleted there, and one that became the same as another.
    func testABookPutInAFolderMeanwhileGoesWhereTheFolderGoes() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-book-added-meanwhile"))
        let talks = BookFolder(name: "Talks", dateCreated: Date(timeIntervalSince1970: 1_000)), old = BookFolder(name: "Old", parentPath: "Talks")
        let essays = BookFolder(name: "Essays", dateCreated: Date(timeIntervalSince1970: 2_000))
        let moved = SyncTestFixtures.book(title: "Tide Tables")
        var onMac = SyncTestFixtures.library(books: [moved], folders: [talks, old, essays])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: moved), for: moved.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let shared = try await world.sync(world.phone.engine, holding: Library()).library
        XCTAssertEqual(shared.folders.count, 3)

        onMac.folders = [BookFolder(id: talks.id, name: "Lectures", dateCreated: talks.dateCreated), essays]
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let inTalks = SyncTestFixtures.book(title: "Harbor Signals", folderPath: "Talks")
        let inOld = SyncTestFixtures.book(title: "Signal Flags", folderPath: "Talks/Old")
        let phone = try await world.sync(world.phone.engine, holding: shared) { library in
            library.books.append(contentsOf: [inTalks, inOld])
            library.edit(moved.id) { $0.folderPath = "Talks" }
        }
        let paths = Dictionary(phone.library.books.map { ($0.title, $0.folderPath) }, uniquingKeysWith: { "\($0) and \($1)" })
        XCTAssertEqual(paths, ["Tide Tables": "Lectures", "Harbor Signals": "Lectures", "Signal Flags": "Lectures"])
        for book in [inTalks, inOld] { try await world.phone.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.sync(world.phone.engine, holding: phone.library)

        // Essays is renamed to Lectures as well, so it becomes one with the older folder of that name.
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(Set(onMac.books.map(\.folderPath)), ["Lectures"])
        let entry = SyncTestFixtures.entry(.folder(essays.id, .name), .string("Lectures"), wall: 5)
        let fold = SyncMerge.apply(SyncTestFixtures.registers([entry]), to: onMac, voices: nil)
        var current = onMac
        let late = SyncTestFixtures.book(title: "Fog Bells", folderPath: "Essays")
        current.books.append(late)
        let moves = SyncRowMerge.folderMoves(applying: fold, start: onMac, current: current, added: [])
        XCTAssertEqual(moves.library.folders.map(\.fullPath), ["Lectures"])
        XCTAssertEqual(moves.library.books.last?.folderPath, "Lectures")
        XCTAssertEqual(moves.bookIDs, [late.id], "its package moves too")
    }

    /// A folder deleted on the Mac with its books, while one of them is open on the iPhone: the folder goes there at
    /// once, and the open book waits. Waiting, it says nothing that would bring it back, and it goes once it is closed.
    func testABookOpenWhileItsFolderIsDeletedDoesNotComeBack() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-open-in-deleted-folder"))
        let talks = BookFolder(name: "Talks")
        let open = SyncTestFixtures.book(title: "Tide Tables", folderPath: "Talks"), other = SyncTestFixtures.book(title: "Harbor Signals")
        let onMac = SyncTestFixtures.library(books: [open, other], folders: [talks])
        try await world.mac.engine.record(library: onMac)
        for book in onMac.books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let shared = try await world.sync(world.phone.engine, holding: Library()).library

        let left = SyncTestFixtures.library(books: [other])
        _ = try await world.sync(world.mac.engine, holding: left)
        let waiting = try await world.sync(world.phone.engine, holding: shared, open: [open.id])
        XCTAssertEqual(Set(waiting.library.books.map(\.id)), [open.id, other.id])
        XCTAssertEqual(waiting.library.folders, [])
        XCTAssertEqual(waiting.sentBack, 0)
        let closed = try await world.sync(world.phone.engine, holding: waiting.library).library
        XCTAssertEqual(closed.books.map(\.id), [other.id])
        let mac = try await world.sync(world.mac.engine, holding: left).library
        XCTAssertEqual(mac.books.map(\.id), [other.id])
    }

    /// The iPhone can't read its Reading List, and the listener starts a new one. Nothing is taken off the Mac's for
    /// that, and the Mac's books come back to the iPhone's list beside the new one (B119).
    func testANewListInAnUnreadableOnesPlaceTakesNothingOffTheOthers() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-unreadable-list"))
        let books = ["Tide Tables", "Harbor Signals", "Ferry Timetables"].map { SyncTestFixtures.book(title: $0) }
        var onMac = SyncTestFixtures.library(books: books)
        onMac.readingList = ReadingList(bookIDs: [books[0].id, books[1].id])
        try await world.mac.engine.record(library: onMac)
        for book in books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        var phone = try await world.sync(world.phone.engine, holding: Library()).library

        phone.readingList = try JSONDecoder().decode(ReadingList.self, from: Data(#"{"bookIDs":{"later":true}}"#.utf8))
        let unread = try await world.phone.engine.record(library: phone).recorded
        XCTAssertEqual(unread, 0)
        phone.readingList.append([books[2].id])
        let started = try await world.phone.engine.record(library: phone).recorded
        XCTAssertEqual(started, 1, "only the book just put on the list")
        phone = try await world.sync(world.phone.engine, holding: phone).library
        XCTAssertEqual(Set(phone.readingList.bookIDs), Set(books.map(\.id)))
        let mac = try await world.sync(world.mac.engine, holding: onMac).library
        XCTAssertEqual(mac.readingList.bookIDs, phone.readingList.bookIDs)
        // From then on the list is compared as ever.
        phone.readingList.remove([books[0].id])
        let removed = try await world.phone.engine.record(library: phone).recorded
        XCTAssertEqual(removed, 1)
    }

    /// A book deleted on one device while it is open on the other keeps its place on the Reading List there too, until
    /// its reader closes. Nothing is sent of it: it was sent as taken off the list by the device it was open on. Its place
    /// is the one its key gives it, among what else arrived. At any other, a book would get a new key, sent as a change.
    func testABookDeletedWhileOpenKeepsItsPlaceOnTheListUntilItCloses() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-open-on-the-list"))
        let before = SyncTestFixtures.book(title: "Harbor Signals"), open = SyncTestFixtures.book(title: "Tide Tables")
        let after = SyncTestFixtures.book(title: "Ferry Timetables")
        var onMac = SyncTestFixtures.library(books: [before, open, after])
        onMac.readingList = ReadingList(bookIDs: onMac.books.map(\.id))
        try await world.mac.engine.record(library: onMac)
        for book in onMac.books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let shared = try await world.sync(world.phone.engine, holding: Library()).library

        // The Mac moves the open book up, and then deletes it and lists another first.
        onMac.readingList.move(open.id, .up)
        try await world.mac.engine.record(library: onMac)
        onMac.removeBook(id: open.id)
        onMac.readingList.move(after.id, .up)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let waiting = try await world.sync(world.phone.engine, holding: shared, open: [open.id])
        XCTAssertEqual(Set(waiting.library.readingList.bookIDs), [before.id, open.id, after.id])
        XCTAssertEqual(waiting.library.readingList.bookIDs.filter { $0 != open.id }, [after.id, before.id])
        XCTAssertEqual(waiting.sentBack, 0)
        let closed = try await world.sync(world.phone.engine, holding: waiting.library)
        XCTAssertEqual(closed.library.books.count, 2)
        XCTAssertEqual(closed.library.readingList.bookIDs, [after.id, before.id])
        XCTAssertEqual(closed.sentBack, 0)
    }

    /// The listener moves on in a book while a merge takes it off the Reading List. The place is their own change, and
    /// the list is the merge's: sent again as taken off here and now, it would win over the other device's later wish.
    func testListeningMeanwhileDoesNotSendTheMergesListBack() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-listen-meanwhile"))
        // The second book shows that the merge landed: one of which nothing did counts as never saved.
        let book = SyncTestFixtures.book(title: "Tide Tables"), other = SyncTestFixtures.book(title: "Fog Bells")
        var onMac = SyncTestFixtures.library(books: [book, other])
        onMac.readingList = ReadingList(bookIDs: [book.id])
        try await world.mac.engine.record(library: onMac)
        for row in onMac.books { try await world.mac.engine.recordContent(SyncTestFixtures.content(of: row), for: row.id) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let shared = try await world.sync(world.phone.engine, holding: Library()).library

        // The Mac has another place in it too, so the place the phone saves meanwhile leaves the row to the next merge.
        onMac.readingList.remove([book.id])
        onMac.edit(book.id) { $0.readingPosition = ReadingPosition(characterOffset: 100) }
        _ = try await world.sync(world.mac.engine, holding: onMac)
        let phone = try await world.sync(world.phone.engine, holding: shared, meanwhile: { library in
            library.edit(book.id) { $0.readingPosition = ReadingPosition(characterOffset: 900) }
        })
        XCTAssertTrue(phone.library.readingList.bookIDs.isEmpty)
        XCTAssertEqual(phone.library.books.first { $0.id == book.id }?.readingPosition?.characterOffset, 900)
        XCTAssertEqual(phone.sentBack, 1, "more than the place was sent")
    }

    /// The third device gets the iPhone's book before the Mac's folder it is in, and records once in between
    /// (B117). The book is there at once, at the top level, and moves into its folder when that arrives; the
    /// device never sends the top level as a move.
    func testABookStaysInViewWhileItsFolderIsOnItsWay() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("three-devices-folder"))
        let shelf = BookFolder(name: "News")
        try await world.mac.engine.record(library: SyncTestFixtures.library(folders: [shelf]))
        _ = try await world.mac.engine.exchange(in: world.folder)
        // The phone publishes its empty snapshot before reading the Mac.
        _ = try await world.phone.engine.exchange(in: world.folder)
        let shared = await world.phone.engine.application(for: Library(), voices: nil)
        try await world.phone.engine.didApply(shared, keys: shared.appliedKeys)
        let row = SyncTestFixtures.book(folderPath: shelf.fullPath)
        var phone = shared.library
        phone.books = [row]
        try await world.phone.engine.record(library: phone)
        try await world.phone.engine.recordContent(SyncTestFixtures.content(of: row), for: row.id)
        _ = try await world.phone.engine.exchange(in: world.folder)

        let third = try SyncEngine(
            local: SyncLocalFiles(root: world.sandbox.appendingPathComponent("third")),
            identity: SyncDeviceIdentity(name: "Third", platform: "test", appVersion: "0.6.8", installID: "third")
        )
        try await third.record(library: Library())
        // The Mac wrote changes 1 and snapshot 2, the phone snapshot 1
        // and changes 2 and 3. Only the Mac's files are late.
        let late = [SyncNames.changeFile(seq: 1, kind: .changes), SyncNames.changeFile(seq: 2, kind: .snapshot)]
        for name in late { world.drive.setNotDownloaded(name) }
        _ = try await third.exchange(in: world.folder)
        let key = SyncKey.book(row.id, .folder)
        let target = await third.entry(for: key)
        XCTAssertEqual(target?.value, SyncValueCoding.id(shelf.id))
        let waiting = await third.application(for: Library(), voices: nil)
        XCTAssertEqual(waiting.booksToAdd.map(\.book.folderPath), [""])
        XCTAssertFalse(waiting.appliedKeys.contains(key))
        try await third.didApply(waiting, keys: waiting.appliedKeys)
        var current = waiting.library
        current.books += waiting.booksToAdd.map(\.book)
        let said = try await third.record(library: current)
        XCTAssertEqual(said.recorded, 0)
        for name in late { world.drive.setNotDownloaded(name, false) }
        _ = try await third.exchange(in: world.folder)
        let arrived = await third.application(for: current, voices: nil)
        XCTAssertEqual(arrived.library.books.map(\.folderPath), [shelf.fullPath])
        let after = await third.entry(for: key)
        XCTAssertEqual(after, target)
    }

    /// An iPhone whose index was lost, its library made again from the books on its disk, sends a Mac that still has
    /// everything none of the loss (B98): the Mac keeps its reading list, its folders, and what it changed meanwhile,
    /// and the iPhone takes those changes.
    func testALibraryMadeAgainOnThePhoneTakesNothingFromTheMac() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-lost-index"))
        let novels = BookFolder(name: "Novels"), essays = BookFolder(name: "Essays")
        let moved = SyncTestFixtures.book(title: "Moved", folderPath: "Novels")
        let deleted = SyncTestFixtures.book(title: "Deleted", folderPath: "Novels")
        let others = ["Novels", "Essays", "", "", ""].map { SyncTestFixtures.book(folderPath: $0) }
        var onMac = SyncTestFixtures.library(books: [moved, deleted] + others, folders: [novels, essays])
        onMac.readingList = ReadingList(bookIDs: [others[2].id, moved.id, others[0].id], continuation: .stop, skipsFinished: false, removesFinished: true)
        // Both devices hold the library and have recorded it.
        try await world.mac.engine.record(library: onMac)
        try await world.phone.engine.record(library: onMac)
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)

        // While the iPhone can't read its index, the Mac moves a book, deletes another, and lists a third.
        var madeAgain = SyncTestFixtures.library(books: onMac.books, folders: [BookFolder(name: "Essays"), BookFolder(name: "Novels")])
        onMac.books[0].folderPath = "Essays"
        onMac.removeBook(id: deleted.id)
        onMac.readingList = ReadingList(bookIDs: [others[1].id, others[2].id, moved.id, others[0].id], continuation: .stop, skipsFinished: false, removesFinished: true)
        try await world.mac.engine.record(library: onMac)
        _ = try await world.mac.engine.exchange(in: world.folder)

        // The iPhone starts with the library made from its disk, and what its own baseline remembers.
        try world.restart(\.phone)
        madeAgain = world.phone.files.loadBaseline().restoringArrangement(of: madeAgain, readingList: true)
        let sent = try await world.phone.engine.record(library: madeAgain)
        XCTAssertEqual(sent.recorded, 0, "a library made again has nothing to say")
        _ = try await world.phone.engine.exchange(in: world.folder)
        let onPhone = await world.phone.engine.application(for: madeAgain, voices: nil)
        try await world.phone.engine.didApply(onPhone, keys: onPhone.appliedKeys)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let afterwards = await world.mac.engine.application(for: onMac, voices: nil)

        XCTAssertEqual(afterwards.library, onMac, "the Mac keeps all it had")
        XCTAssertTrue(afterwards.booksToAdd.isEmpty, "no deleted book comes back")
        XCTAssertEqual(onPhone.library.readingList, onMac.readingList)
        XCTAssertEqual(onPhone.booksToRemove, [deleted.id])
        XCTAssertEqual(onPhone.library.books.first { $0.id == moved.id }?.folderPath, "Essays")
        XCTAssertEqual(Set(onPhone.library.folders.map(\.id)), [novels.id, essays.id])
    }

    /// After losing its baseline a device defers to known undated values.
    /// Changes made meanwhile on the other device still come to it (B109).
    func testALostBaselineOutranksNothing() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-lost-baseline"))
        let book = SyncTestFixtures.book(title: "Tide Tables"), listed = SyncTestFixtures.book(title: "Harbor Signals")
        let onPhone = SyncTestFixtures.library(books: [book, listed])
        try await world.mac.engine.record(library: onPhone)
        try await world.phone.engine.record(library: onPhone)
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)

        var renamed = book
        renamed.title = "Tide Tables, Corrected"
        var onMac = SyncTestFixtures.library(books: [renamed, listed])
        onMac.readingList = ReadingList(bookIDs: [listed.id], continuation: .stop)
        try await world.mac.engine.record(library: onMac)
        _ = try await world.mac.engine.exchange(in: world.folder)

        try FileManager.default.removeItem(at: world.phone.files.baselineURL)
        try world.restart(\.phone)
        let said = try await world.phone.engine.record(library: onPhone)
        XCTAssertEqual(said.recorded, 0, "the registers already know every undated value")
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let phoneAfterwards = await world.phone.engine.application(for: onPhone, voices: nil)
        let macAfterwards = await world.mac.engine.application(for: onMac, voices: nil)
        XCTAssertEqual(macAfterwards.library, onMac, "the Mac keeps what it changed")
        XCTAssertEqual(phoneAfterwards.library, onMac, "and the iPhone takes it")
    }

    /// A write made late on the Mac must not beat a place listened to
    /// later on a phone whose baseline was lost. Each sees its own first.
    func testLaterOfflinePlaceWinsOverDelayedMacRecord() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-late-place"))
        let row = SyncTestFixtures.book()
        let initial = SyncTestFixtures.library(books: [row])
        try await world.mac.engine.record(library: initial)
        try await world.phone.engine.record(library: initial)
        try world.phone.files.saveBaseline(SyncProjection())
        try world.restart(\.phone)
        var earlier = row
        var place = ReadingPosition(characterOffset: 50)
        place.lastUpdated = Date(timeIntervalSince1970: 2_000)
        earlier.readingPosition = place
        var later = row
        place.characterOffset = 12
        place.lastUpdated = Date(timeIntervalSince1970: 3_000)
        later.readingPosition = place
        let mac = SyncTestFixtures.library(books: [earlier])
        let phone = SyncTestFixtures.library(books: [later])
        try await world.phone.engine.record(library: phone)
        try await world.mac.engine.record(library: mac)
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)
        let onMac = await world.mac.engine.application(for: mac, voices: nil)
        let onPhone = await world.phone.engine.application(for: phone, voices: nil)
        XCTAssertEqual(onMac.library.books.first?.readingPosition, place)
        XCTAssertEqual(onPhone.library.books.first?.readingPosition, place)
    }

    /// A listener who goes on from the Mac's place on the iPhone keeps the iPhone's place, though the Mac's clock is
    /// five minutes ahead and so dates its own place later.
    func testAPlaceThatFollowsAnotherWinsWhateverTheClocksSay() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-fast-clock"))
        world.mac.engine = try SyncEngine(local: world.mac.files, identity: world.mac.identity, now: { Date().addingTimeInterval(300) })
        var book = SyncTestFixtures.book()
        var place = ReadingPosition(characterOffset: 50)
        place.lastUpdated = Date().addingTimeInterval(300)
        book.readingPosition = place
        let onMac = SyncTestFixtures.library(books: [book])
        try await world.mac.engine.record(library: onMac)
        try await world.mac.engine.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        _ = try await world.sync(world.mac.engine, holding: onMac)
        var onPhone = try await world.sync(world.phone.engine, holding: Library()).library
        XCTAssertEqual(onPhone.books.first?.readingPosition?.characterOffset, 50)

        place.characterOffset = 99
        place.lastUpdated = Date()
        onPhone.edit(book.id) { $0.readingPosition = place }
        let phone = try await world.sync(world.phone.engine, holding: onPhone)
        XCTAssertEqual(phone.library.books.first?.readingPosition?.characterOffset, 99)
        let mac = try await world.sync(world.mac.engine, holding: onMac)
        XCTAssertEqual(mac.library.books.first?.readingPosition?.characterOffset, 99)
    }

    /// A list of rules that a merge could not write is as it was, also when it can't be read at the next record, as in the
    /// middle of an edit. The rule it lacks after that was deleted by nobody (FR117, B379).
    func testAListOfRulesThatAMergeLeftAloneDeletesNothing() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-rules-left-alone"))
        let phone = world.phone.engine, library = Library(), list = SyncRuleFiles(text: [])
        let rule = SubstitutionRule(pattern: "Bree", replacement: "Bray")
        try await world.mac.engine.record(library: library, rules: SyncRuleFiles(text: [rule]))
        _ = try await world.mac.engine.exchange(in: world.folder)
        try await phone.record(library: library, rules: list)
        _ = try await phone.exchange(in: world.folder)
        let merge = await phone.application(for: library, rules: list, voices: nil)
        XCTAssertEqual(merge.rules.changed.count, 1)
        try await phone.didApply(merge, keys: merge.appliedKeys.filter { $0.ruleList == nil })
        for files in [SyncRuleFiles(), list] {
            let record = try await phone.record(library: library, rules: files)
            XCTAssertEqual(record.recorded, 0)
        }
    }

    /// A device that folds its folder into another's changes both book
    /// and child references locally. Neither is a fresh move to publish.
    func testApplyingAFoldDoesNotStampMovesOrADeferredRemoval() async throws {
        for isUnsaved in [false, true] { try await checkFold(isUnsaved: isUnsaved) }
    }

    /// At first the fold doesn't land: the device defers it and keeps its rows, or can't save it and has it in memory (B379).
    private func checkFold(isUnsaved: Bool) async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-fold-\(isUnsaved)"))
        let macID = await world.mac.engine.deviceID
        let phoneID = await world.phone.engine.deviceID
        let keeper = macID < phoneID ? world.mac : world.phone
        let folding = macID < phoneID ? world.phone : world.mac
        let theirs = BookFolder(name: "Programs")
        let mine = BookFolder(name: "programs")
        let child = BookFolder(name: "Interviews", parentPath: mine.fullPath)
        let book = SyncTestFixtures.book(folderPath: mine.fullPath)
        let original = SyncTestFixtures.library(books: [book], folders: [mine, child])
        try await keeper.engine.record(library: SyncTestFixtures.library(folders: [theirs]))
        try await folding.engine.record(library: original)
        _ = try await keeper.engine.exchange(in: world.folder)
        _ = try await folding.engine.exchange(in: world.folder)
        let first = await folding.engine.application(for: original, voices: nil)
        XCTAssertEqual(first.entriesToRecord[.folder(mine.id, .presence)], SyncValueCoding.id(theirs.id))
        try await folding.engine.didApply(first, keys: [])
        let held = isUnsaved ? first.library : original
        let unsent = try await folding.engine.record(library: held)
        XCTAssertEqual(unsent.recorded, 0, "\(isUnsaved)")
        let waiting = await folding.engine.entry(for: .folder(mine.id, .presence))
        XCTAssertEqual(waiting?.value, .bool(true))
        let second = await folding.engine.application(for: held, voices: nil)
        try await folding.engine.didApply(second, keys: second.appliedKeys)
        let folded = await folding.engine.entry(for: .folder(mine.id, .presence))
        XCTAssertEqual(folded?.value, SyncValueCoding.id(theirs.id), "\(isUnsaved)")
        for _ in 0..<2 {
            let replay = await folding.engine.application(for: first.library, voices: nil)
            try await folding.engine.didApply(replay, keys: replay.appliedKeys)
            let record = try await folding.engine.record(library: replay.library)
            XCTAssertEqual(record.recorded, 0)
        }
    }

    /// A device restarted between exchanges, as after a crash, still ends with the same state.
    func testARestartBetweenExchangesChangesNothing() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("two-devices-restart"))
        try await world.mac.engine.recordKeep(true, for: [first])
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        try world.restart(\.phone)
        try await world.mac.engine.recordKeep(true, for: [second])
        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        let kept = await world.phone.engine.keptBookIDs()
        XCTAssertEqual(kept, [first, second])
    }
}

/// A run, an exchange, and a copy stopped after each step and started afresh (FR43, section 11): each change
/// is in the outbox or the folder, nothing is lost, nothing is sent twice.
final class SyncInterruptionTests: XCTestCase {
    /// A copy that stops after the first file leaves nothing lost or doubled once the exchange is run again.
    func testAnInterruptedExchangeIsFinishedByTheNextOne() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("interrupt-exchange"))
        for _ in 1...3 { try await world.mac.engine.recordKeep(true, for: [UUID()]) }
        world.drive.failCopies(after: 1)
        do {
            _ = try await world.mac.engine.exchange(in: world.folder)
            XCTFail("the copy was stopped")
        } catch {}
        try world.restart(\.mac)
        world.drive.failCopies(after: nil)
        _ = try await world.mac.engine.exchange(in: world.folder)
        XCTAssertEqual(Set(world.drive.copiedPaths).count, world.drive.copiedPaths.count, "no file went twice")
        _ = try await world.phone.engine.exchange(in: world.folder)
        let kept = await world.phone.engine.keptBookIDs()
        XCTAssertEqual(kept.count, 3)
    }
}

/// A run stopped after each of its steps in turn (section 11), then started afresh on the same files.
extension SyncInterruptionTests {
    /// After a stop at any step: every change made before it is in the folder or still in the outbox, never lost or
    /// doubled; the library is as it was; and a second device ends with the same state as the first.
    func testAStopAfterEveryStepLosesNothing() async throws {
        for step in SyncStep.allCases {
            try await checkAStop(after: step)
        }
    }

    /// One stop: the Mac records its library and a keep, exchanges, and is stopped after `step`; it restarts, and
    /// the two devices meet.
    private func checkAStop(after step: SyncStep) async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("interrupt-\(step.rawValue)"))
        let rows = [SyncTestFixtures.book(title: "One"), SyncTestFixtures.book(title: "Two")]
        let library = SyncTestFixtures.library(books: rows)
        let keep = UUID()
        let theirs = UUID()
        // The iPhone wrote something for the Mac to read, merge, and apply.
        try await world.phone.engine.recordKeep(true, for: [theirs])
        _ = try await world.phone.engine.exchange(in: world.folder)

        // The Mac works until the stop. The stop throws at `step` wherever the step is reached.
        struct Stop: Error {}
        let reachedIt = OSAllocatedUnfairLock(initialState: false)
        await world.mac.engine.setStopAfter { reached in
            if reached == step {
                reachedIt.withLock { $0 = true }
                throw Stop()
            }
        }
        _ = try? await world.mac.engine.record(library: library)
        try? await world.mac.engine.recordKeep(true, for: [keep])
        _ = try? await world.mac.engine.exchange(in: world.folder)
        let application = await world.mac.engine.application(for: library, voices: nil)
        try? await world.mac.engine.didApply(application, keys: application.appliedKeys)

        XCTAssertTrue(reachedIt.withLock { $0 }, "the stop after \(step) was never reached")

        // Started afresh on the same files, as after a crash: the app records again, exchanges, and applies.
        try world.restart(\.mac)
        let relaunched = world.mac.engine
        _ = try await relaunched.record(library: library)
        let again = try await relaunched.exchange(in: world.folder)
        XCTAssertNil(again.uploadProblem, "after a stop after \(step)")
        let rebuilt = await relaunched.application(for: library, voices: nil)
        try await relaunched.didApply(rebuilt, keys: rebuilt.appliedKeys)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await relaunched.exchange(in: world.folder)

        // The library opens, and every row is still there.
        XCTAssertEqual(rebuilt.library.books.map(\.id), rows.map(\.id), "rows are kept after a stop after \(step)")

        // Every change made before the stop is in the state: the keep, the rows' presence, and the other device's keep.
        let macKept = await relaunched.keptBookIDs()
        let phoneKept = await world.phone.engine.keptBookIDs()
        XCTAssertEqual(macKept, [keep, theirs], "the Mac's keeps after a stop after \(step)")
        XCTAssertEqual(phoneKept, macKept, "the iPhone ends with the Mac's keeps after a stop after \(step)")
        for row in rows {
            let onMac = await relaunched.entry(for: .book(row.id, .presence))
            let onPhone = await world.phone.engine.entry(for: .book(row.id, .presence))
            XCTAssertEqual(onMac?.value, .bool(true), "a row recorded by the Mac after a stop after \(step)")
            XCTAssertEqual(onPhone?.value, onMac?.value, "the iPhone holds the same row after a stop after \(step)")
        }
        // Nothing went into the folder twice. Files are told apart by their path: both devices write seq 1, seq 2, and so
        // on, so the same bare name in two devices' folders is two files.
        XCTAssertEqual(Set(world.drive.copiedPaths).count, world.drive.copiedPaths.count, "a file went twice after a stop after \(step): \(world.drive.copiedPaths)")
    }
}

/// Each moment in each network case (FR43, section 11): the library stays whole, every wait is bounded, and
/// the status can say what happened.
final class SyncNetworkCaseTests: XCTestCase {
    /// Offline: files not downloaded are not waited for; the read says it was refused at once.
    func testOfflineReadsAreRefusedAtOnce() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("network-offline"))
        try await world.mac.engine.recordKeep(true, for: [UUID()])
        _ = try await world.mac.engine.exchange(in: world.folder)
        let macID = await world.mac.engine.deviceID
        for name in [SyncNames.changeFile(seq: 1, kind: .changes), SyncNames.changeFile(seq: 2, kind: .snapshot)] {
            world.drive.setNotDownloaded(name)
        }
        world.drive.setOffline(true)
        let result = try await world.phone.engine.exchange(in: world.folder)
        XCTAssertTrue(result.read.sawOffline)
        XCTAssertEqual(result.read.cursors.merged[macID] ?? 0, 0)
        XCTAssertTrue(world.drive.readLimits.allSatisfy { $0 <= .seconds(30) }, "every wait was bounded")
    }

    /// The folder lost: the outbox keeps growing and is sent when the folder is back.
    func testALostFolderKeepsTheChangesForLater() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("network-lost"))
        world.drive.setFolderLost(true)
        try await world.mac.engine.recordKeep(true, for: [UUID()])
        do {
            _ = try await world.drive.withFolder { _ in 0 }
            XCTFail("the folder is lost")
        } catch { XCTAssertEqual(error as? SyncProblem, .folderMissing) }
        let waiting = await world.mac.engine.pendingChanges()
        XCTAssertEqual(waiting, 1)
        world.drive.setFolderLost(false)
        let result = try await world.mac.engine.exchange(in: world.folder)
        XCTAssertEqual(result.pendingChanges, 0)
    }

    /// A drive that refuses for room: the upload problem is reported, and the changes stay counted.
    func testAFullDriveIsReported() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("network-full"))
        world.drive.setUpload(.failed(.outOfSpace))
        try await world.mac.engine.recordKeep(true, for: [UUID()])
        let result = try await world.mac.engine.exchange(in: world.folder)
        XCTAssertEqual(result.uploadProblem, .outOfSpace)
        XCTAssertEqual(result.pendingChanges, 1)
    }
}
