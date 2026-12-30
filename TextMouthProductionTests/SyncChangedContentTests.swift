import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
import TextMouthParsers

/// A library host whose packages are in a folder of the test's own: it makes a
/// placeholder for each book another device added and names each book's file in
/// its row, as `LibraryViewModel` does, and notes what the sync tells it of a
/// book's changed files.
@MainActor private final class PackageHost: SyncLibraryHost {
    var library = Library()
    var maySyncNow = true
    /// Where this device's packages are.
    let libraryDirectory: URL
    /// The center, for the store a placeholder's pointer names.
    weak var center: SyncCenter?
    /// The books in use now.
    var busy: Set<UUID> = []
    /// When set, how many more times the sync finds every book free before each is in use: a book a person
    /// opens while the sync is at work. Nil leaves `busy` to answer.
    var freeForLooks: Int?
    /// What a person does right after the center has looked up a book, while its next step still waits. Runs once.
    var afterLookup: (@MainActor () -> Void)?
    /// How many earlier lookups to leave alone before that command.
    var lookupsBeforeAction = 0
    /// What happens on the main thread while the package takes an update's files: a person's command that comes in then.
    /// Called once, right after the sync has asked for the second time whether the book is free, the last thing it does
    /// there before the files move in.
    var asFilesMoveIn: (@MainActor () -> Void)?
    private var looks = 0
    /// Each update the sync reported, in order.
    var updates: [StoreUpdateOutcome] = []
    /// Each reading choice the sync asked the host to apply, before the host decides whether it can.
    var readingChoices: [SyncSharedValueUpdate] = []
    /// Whether the library can be written to the disk, and whether it can when a merge has changed it.
    var savesRows = true, savesMerges = true
    /// How many books had files away each time the sync had the library look, in order.
    var booksAway: [Int] = []

    init(libraryDirectory: URL) {
        self.libraryDirectory = libraryDirectory
    }

    func applySync(_ application: SyncApplication, from start: Library) async -> Set<SyncKey> {
        var merged = application.library
        for new in application.booksToAdd where !merged.books.contains(where: { $0.id == new.book.id }) {
            guard let storeID = center?.storeID,
                  let book = try? SyncPlaceholder.makePackage(for: new, storeID: storeID, libraryDirectory: libraryDirectory) else { continue }
            merged.books.append(book)
        }
        library = merged
        return savesMerges ? application.appliedKeys : []
    }

    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool) {
        booksAway.append(library.books.filter { StoreFetch.isMissingFiles(syncPackage(of: $0).url) }.count)
    }

    /// Return the row as it was when this lookup began, even when the next command replaces it.
    func bookByID(_ id: UUID) -> Book? {
        let row = library.books.first { $0.id == id }
        if lookupsBeforeAction > 0 {
            lookupsBeforeAction -= 1
            return row
        }
        let next = afterLookup
        afterLookup = nil
        next?()
        return row
    }

    func syncPackage(of book: Book) -> BookPackage {
        BookPackage(
            bookID: book.id, url: SyncPlaceholder.packageDirectory(of: book, in: libraryDirectory),
            isPackage: true, isAudio: book.format.isAudio
        )
    }

    func isBookBusyForSync(_ id: UUID) -> Bool {
        if let command = asFilesMoveIn {
            looks += 1
            if looks == 2 {
                asFilesMoveIn = nil
                // In line ahead of the update's own way back to the main thread.
                Task { @MainActor in command() }
            }
        }
        guard let left = freeForLooks else { return busy.contains(id) }
        guard left > 0 else { return true }
        freeForLooks = left - 1
        return false
    }

    func syncDidFetch(bookID: UUID, contentPath: String?) {
        nameFile(of: bookID, contentPath)
    }

    func syncDidUpdateContent(bookID: UUID, content: SyncContent, outcome: StoreUpdateOutcome) {
        updates.append(outcome)
        guard outcome.changedContent else { return }
        library.edit(bookID) { $0.takeFiles(of: content) }
        nameFile(of: bookID, outcome.contentPath)
    }

    func syncSaveRows() async -> Bool { savesRows }

    /// Without a save, neither library.json nor a book's own record has what the host holds.
    var syncUnsavedRecords: SyncUnsavedRecords {
        savesRows && savesMerges ? SyncUnsavedRecords() : SyncUnsavedRecords(index: true, books: Set(library.books.map(\.id)))
    }

    /// Record the request. The test host has no reader for the new encoding.
    func syncApplySharedValue(_ update: SyncSharedValueUpdate) async -> SyncSharedValueOutcome {
        readingChoices.append(update)
        return .left
    }

    /// Finds each place as a recording that takes ten tenths of a second for a letter would have it.
    func syncPlacesInRecording(_ places: [SyncKey: JSONValue], of id: UUID) async -> [SyncKey: JSONValue] {
        guard let row = library.books.first(where: { $0.id == id }), !StoreFetch.isMissingFiles(syncPackage(of: row).url) else { return [:] }
        return places.compactMapValues { value in
            guard case .object(var place) = value, case .integer(let letters)? = place["characterOffset"] else { return nil }
            place["characterOffset"] = .integer(letters * 10)
            place["anchor"] = nil
            return .object(place)
        }
    }

    /// Has the row of the book `id` name `path` in its package. The sync reports a row that names none of the book's
    /// files as an update, and uploads no change of the book before it is right (`StorePointer.nameMissed`).
    private func nameFile(of id: UUID, _ path: String?) {
        guard let path, let index = library.books.firstIndex(where: { $0.id == id }) else { return }
        library.books[index].filePath = syncPackage(of: library.books[index]).url.appendingPathComponent(path).path
    }
}

/// A book's changed files reach the other devices (B37). Two `SyncCenter`s, each
/// with a library of its own, sync through one folder; all of it is in the test's
/// sandbox, and the folder's place in iCloud Drive is a test's answer. Before B37
/// a book was uploaded once and never again, and a device that held it never
/// looked at its content: the first test here failed.
///
/// The pure halves are here too: what the merge lists for a held book
/// (`SyncMerge.apply`), and which version the engine says a device holds.
@MainActor
final class SyncChangedContentTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    override func tearDown() async throws {
        SyncActivity.reset()
        try await super.tearDown()
    }

    // MARK: - Two devices

    /// One device: its center, its host, where its packages are, and the preferences that hold its
    /// folder's bookmark, its store, and its install's ID.
    private struct Device {
        var center: SyncCenter
        var host: PackageHost
        var dataDirectory: URL
        var preferences: UserDefaults
        var spoken: Spoken
    }

    /// What a device's center says aloud.
    @MainActor private final class Spoken {
        var lines: [String] = []
    }

    /// The names of the files a package of these tests holds.
    private enum Name {
        static let book = "book.txt"
        static let record = "bookInfo.json"
        static let text = "content.md"
        static let descriptions = "descriptions.json"
        static let transcript = "transcript.json"
    }

    /// Two devices that hold one book whole, synced and at rest.
    private struct World {
        var mac: Device
        var phone: Device
        /// The sync folder.
        var folder: URL
        var bookID: UUID
        /// The book's package on each device.
        var macPackage: URL
        var phonePackage: URL
    }

    /// A device named `name` in `sandbox`, whose sync folder is in iCloud Drive by the test's answer.
    ///
    /// A device started again on a library that is already there (TextMouth launched again, a newer
    /// TextMouth installed, a library restored from a backup) is given that library's data directory, its
    /// rows, and the preferences it starts with; its center installs with the rows already in place, as
    /// `LibraryViewModel` installs it once it has the library.
    ///
    /// Unless a test says otherwise, its connection costs nothing, so an update's fetch may start, and its disk has room.
    private func makeDevice(
        _ name: String, in sandbox: URL, drive: URL,
        preferences: UserDefaults? = nil, dataDirectory: URL? = nil, library: Library = Library(),
        makeAccess: @escaping @Sendable @MainActor (Data) -> any SyncFolderAccess = { PlainSyncFolderAccess(bookmark: $0) },
        connection: NetworkPathReport = NetworkPathReport(isSatisfied: true), freeSpace: @escaping @Sendable () -> Int64 = { 100_000_000_000 },
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) }
    ) throws -> Device {
        let dataDirectory = dataDirectory ?? sandbox.appendingPathComponent(name, isDirectory: true)
        let libraryDirectory = dataDirectory.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        let preferences = preferences ?? makeSandboxedPreferences("sync-content-\(name)")
        let drivePath = drive.standardizedFileURL.path
        let spoken = Spoken(), isPhone = name == "iPhone"
        let environment = SyncCenterEnvironment(
            preferences: preferences,
            deviceName: name, platform: isPhone ? "ios" : "macos", appVersion: "0.6.2", isPhone: isPhone,
            makeAccess: makeAccess,
            locate: { $0.standardizedFileURL.path.hasPrefix(drivePath) ? .cloud(.iCloudDrive) : .local },
            makeBookmark: { DataDirectoryPreferences.makeBookmark(of: $0) },
            reachability: NetworkReachability(isOnline: { true }, observe: { $0(connection) }),
            now: now,
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
            announce: { spoken.lines.append($0) },
            freeSpace: { _ in freeSpace() },
            pauseWhileJoining: { _ in }
        )
        let center = SyncCenter(environment: environment)
        let host = PackageHost(libraryDirectory: libraryDirectory)
        host.library = library
        host.center = center
        center.install(host: host, dataDirectory: dataDirectory)
        return Device(center: center, host: host, dataDirectory: dataDirectory, preferences: preferences, spoken: spoken)
    }

    /// One sync of `device`, with its backup, and the run after it that sends what the backup recorded.
    private func sync(_ device: Device) async {
        for _ in 0..<2 {
            device.center.moment(.active)
            await device.center.waitUntilIdle()
            await device.center.waitUntilBackupEnds()
        }
    }

    /// Writes `text` as the file `name` of `package`.
    private func write(_ text: String, as name: String, in package: URL) throws {
        try Data(text.utf8).write(to: package.appendingPathComponent(name))
    }

    /// The text of the file `name` of `package`, or nil when it is not there.
    private func text(of name: String, in package: URL) -> String? {
        try? String(contentsOf: package.appendingPathComponent(name), encoding: .utf8)
    }

    /// The manifests the sync folder holds of the book: one for each version uploaded.
    private func manifests(_ world: World) -> [String] {
        let folder = world.folder.appendingPathComponent("Books", isDirectory: true)
            .appendingPathComponent(world.bookID.uuidString.lowercased(), isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".manifest.json") }
    }

    /// The sync folder at `folder`, as the store reads and writes it.
    private func storeFolder(_ folder: URL) throws -> SyncFolder {
        SyncFolder(root: folder, access: PlainSyncFolderAccess(bookmark: try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: folder))))
    }

    /// Downloads the book `id`, which `device` has as a placeholder, from the sync folder, and returns its package.
    /// The host hears of it as it does of the sync's own downloads, which end in `SyncCenter.fetchBook`.
    private func download(_ id: UUID, on device: Device, from folder: URL) async throws -> URL {
        let row = try XCTUnwrap(device.host.library.books.first { $0.id == id }, "the book reached the other device")
        let package = device.host.syncPackage(of: row).url
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        let fetch = StoreFetch(
            folder: try storeFolder(folder), storeID: try XCTUnwrap(device.center.storeID),
            staging: device.dataDirectory.appendingPathComponent("FetchStaging", isDirectory: true)
        )
        device.host.syncDidFetch(bookID: id, contentPath: try await fetch.fetch(package: package))
        return package
    }

    /// The Mac imports a book and sets sync up; the iPhone joins, gets the book as a placeholder, and
    /// fetches it. Both then hold it whole, and nothing waits.
    private func makeWorld(
        source: String = Name.book, content: Data = Data("The book, as it was first imported.".utf8)
    ) async throws -> World {
        let sandbox = try makeSandboxDirectory("sync-content")
        let drive = sandbox.appendingPathComponent("iCloud Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let mac = try makeDevice("Mac", in: sandbox, drive: drive)
        let phone = try makeDevice("iPhone", in: sandbox, drive: drive)

        // The Mac's book: its file, its record, its text, and its picture descriptions.
        let bookID = UUID()
        let macPackage = mac.host.libraryDirectory.appendingPathComponent("A Book.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: macPackage, withIntermediateDirectories: true)
        try content.write(to: macPackage.appendingPathComponent(source))
        try write("{\"title\":\"A Book\"}", as: Name.record, in: macPackage)
        try write("The Mac's reading of the book.", as: Name.text, in: macPackage)
        try write("{\"pictures\":1}", as: Name.descriptions, in: macPackage)
        mac.host.library.books = [Book(
            id: bookID, title: "A Book", author: "Test Fixture", format: .txt,
            filePath: macPackage.appendingPathComponent(source).path, md5Hash: "sync-content-\(bookID.uuidString)",
            folderPath: "", dateAdded: Date(timeIntervalSince1970: 1_600_000_000), tmbDirectoryName: "A Book.tmb"
        )]

        try await mac.center.setUp(in: drive)
        await mac.center.waitUntilIdle()
        await mac.center.waitUntilBackupEnds()
        await sync(mac)
        let folder = drive.appendingPathComponent("TextMouth Sync", isDirectory: true)
        try await phone.center.join(folder)
        await phone.center.waitUntilIdle()
        await sync(phone)

        let phonePackage = try await download(bookID, on: phone, from: folder)
        XCTAssertEqual(text(of: Name.descriptions, in: phonePackage), "{\"pictures\":1}")
        // The iPhone reads its own text from the book, as each device does.
        try write("The iPhone's own, longer reading of the same book.", as: Name.text, in: phonePackage)
        await sync(phone)
        await sync(mac)
        let world = World(mac: mac, phone: phone, folder: folder, bookID: bookID, macPackage: macPackage, phonePackage: phonePackage)
        XCTAssertEqual(manifests(world).count, 1, "one version so far")
        XCTAssertTrue(phone.host.updates.isEmpty)
        return world
    }

    /// A first backup finishes after the run sent the new row. The other device needs its content entry too, even
    /// when the Mac quits before the next sync and the person never edited the new book (B299).
    func testAQuitSendsTheFirstCopyOfANewBook() async throws {
        let world = try await makeWorld()
        let id = try importBook("Newly imported.", on: world.mac)
        world.mac.center.libraryDidChange()
        world.mac.center.moment(.active)
        await world.mac.center.waitUntilIdle()
        await world.mac.center.waitUntilBackupEnds()

        let work = world.mac.center.quitWork()
        if work.isRunning() { await QuitHold.end(work) }
        await sync(world.phone)
        let package = try await download(id, on: world.phone, from: world.folder)
        XCTAssertEqual(text(of: Name.book, in: package), "Newly imported.")
    }

    /// A listener leaves one book while another is downloading. The other device must get the place while the download
    /// still waits, both at quit and when the app leaves the screen (FU21).
    func testASendDoesNotWaitForAnotherBooksDownload() async throws {
        for reason in [SyncReason.quit, .background] {
            let world = try await makeWorld()
            let (mac, drive) = try restartMac(of: world)
            await sync(mac)
            let id = try importBook("A second book.", on: mac)
            // One book has an earlier choice to replace. The other has never had one.
            if reason == .quit {
                mac.host.library.edit(id) { $0.textEncodingRecord = TextEncodingRecord(identifier: "utf-8", source: .chosen) }
            }
            await sync(mac)
            await sync(world.phone)
            try write("Revised edition.", as: Name.book, in: world.phonePackage)
            world.phone.host.library.edit(id) {
                $0.localWPM = 275
                $0.textEncodingRecord = TextEncodingRecord(identifier: "koi8-r", source: .chosen)
            }
            await sync(world.phone)

            let blob = try blobName(of: world.phonePackage)
            // In one order the listener makes a newer choice while this sync waits. Applying the old one
            // after the send would overwrite the change that just went to the phone.
            let choosesAgain = reason == .background
            var reachedDownload = false
            drive.atNextRead(of: blob) { [self] in
                reachedDownload = true
                let before = drive.copiedPaths
                XCTAssertEqual(mac.host.bookByID(id)?.localWPM, 275)
                mac.host.library.edit(id) {
                    $0.readingPosition = ReadingPosition(characterOffset: 8)
                    if choosesAgain { $0.textEncodingRecord = TextEncodingRecord(identifier: "utf-8", source: .chosen) }
                }
                mac.center.libraryDidChange()
                if reason == .quit {
                    var quit = mac.center.quitWork(), gaveUp = false
                    quit.gaveUp = { gaveUp = true }
                    await QuitHold.end(quit)
                    XCTAssertFalse(gaveUp, "the send ended the hold")
                } else {
                    mac.center.moment(.background)
                    let sent = await eventually { drive.copiedPaths != before && !mac.center.quitWork().isRunning() }
                    XCTAssertTrue(sent, "the send finished before the download ended")
                }
                // The read cannot end until the other device has looked in the folder.
                await sync(world.phone)
                XCTAssertEqual(world.phone.host.bookByID(id)?.readingPosition?.characterOffset, 8, "\(reason)")
                XCTAssertFalse(mac.center.quitWork().isRunning(), "the send has finished")
                // Sending the speed back as a local edit would win over a later change on the phone.
                for path in drive.copiedPaths.dropFirst(before.count) where path.hasSuffix(".changes.json") {
                    do {
                        let file = drive.root.appendingPathComponent(path)
                        let changes = try SyncFormats.decodeChangeFile(Data(contentsOf: file), named: file.lastPathComponent)
                        XCTAssertFalse(changes.entries.contains { $0.key == .book(id, .rate) })
                    } catch {
                        XCTFail("Could not read the changes: \(error)")
                    }
                }
            }
            await sync(mac)
            XCTAssertTrue(reachedDownload)
            XCTAssertEqual(text(of: Name.book, in: world.macPackage), "Revised edition.")
            XCTAssertEqual(mac.host.bookByID(id)?.readingPosition?.characterOffset, 8)
            let choices = mac.host.readingChoices.filter { $0.bookID == id && $0.name == BookSharedValues.textEncoding.name }
            XCTAssertEqual(choices.count, choosesAgain ? 0 : 1)
        }
    }

    /// A merge that couldn't be saved goes on to download another book's new file. What the listener takes back of it
    /// meanwhile is their change, though the file of the library never had it (B379).
    func testWhatIsTakenBackOfAnUnsavedMergeDuringADownloadStaysAway() async throws {
        let world = try await makeWorld()
        let (mac, drive) = try restartMac(of: world)
        await sync(mac)
        let id = try importBook("A second book.", on: mac)
        await sync(mac)
        await sync(world.phone)
        try write("Revised edition.", as: Name.book, in: world.phonePackage)
        world.phone.host.library.edit(id) { $0.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)] }
        await sync(world.phone)

        mac.host.savesMerges = false
        var reachedDownload = false
        drive.atNextRead(of: try blobName(of: world.phonePackage)) {
            reachedDownload = true
            XCTAssertEqual(mac.host.bookByID(id)?.bookmarks.count, 1)
            mac.host.library.edit(id) { $0.bookmarks = [] }
            mac.center.libraryDidChange()
        }
        await sync(mac)
        XCTAssertTrue(reachedDownload)
        mac.host.savesMerges = true
        for device in [mac, world.phone, mac] { await sync(device) }
        for device in [mac, world.phone] { XCTAssertEqual(device.host.bookByID(id)?.bookmarks, []) }
    }

    /// Another file of the same name comes for a book, and TextMouth is stopped before the library is saved.
    /// Return the iPhone just starting over the last saved row (FU109).
    private func interruptedUpdate() async throws -> (World, Device, String) {
        let world = try await makeWorld()
        try write("The second edition of the book.", as: Name.book, in: world.macPackage)
        let checksum = try FileImportService.md5Hash(of: world.macPackage.appendingPathComponent(Name.book))
        world.mac.host.library.edit(world.bookID) { $0.md5Hash = checksum }
        await sync(world.mac)
        let saved = world.phone.host.library
        world.phone.host.savesRows = false
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The second edition of the book.")

        return (world, try restartPhone(of: world, with: saved), checksum)
    }

    /// Start the iPhone's TextMouth again with the library as it was last saved.
    private func restartPhone(of world: World, with saved: Library) throws -> Device {
        try makeDevice(
            "iPhone", in: world.phone.dataDirectory.deletingLastPathComponent(), drive: world.folder.deletingLastPathComponent(),
            preferences: world.phone.preferences, dataDirectory: world.phone.dataDirectory, library: saved
        )
    }

    /// The row has the old checksum and text. Tell it of its new file once, even after a failed save.
    func testARowLearnsOfItsNewFileAfterAStopBeforeTheSave() async throws {
        let (world, phone, checksum) = try await interruptedUpdate()
        await sync(phone)
        XCTAssertEqual(phone.host.updates.map(\.changedContent), [true])
        XCTAssertEqual(phone.host.bookByID(world.bookID)?.md5Hash, checksum)
        XCTAssertEqual(manifests(world).count, 2, "nothing went up for it")
    }

    /// A replacement made as the old file's checksum is checked must keep its own row (FU109, B227).
    func testARowReplacedDuringTheChecksumCheckKeepsItsOwnFile() async throws {
        let (world, phone, _) = try await interruptedUpdate()
        let id = world.bookID, name = "My replacement.txt"
        let new = try makeReplacement(of: id, by: name, on: phone)
        let checksum = try FileImportService.md5Hash(of: new.appendingPathComponent(name))
        // Leave the lookup before the fetch alone. Replace just after the one before the checksum.
        phone.host.lookupsBeforeAction = 1
        phone.host.afterLookup = {
            do {
                try self.commitReplacement(of: id, by: name, at: new, on: phone, removingOld: false)
                phone.host.library.edit(id) { $0.md5Hash = checksum }
                phone.host.busy = [id]
            } catch { XCTFail("Could not make the replacement: \(error)") }
        }
        defer { phone.host.afterLookup = nil }
        await sync(phone)
        XCTAssertNil(phone.host.afterLookup)
        XCTAssertEqual(phone.host.bookByID(id)?.md5Hash, checksum)
        XCTAssertEqual(phone.host.bookByID(id)?.bookFileURL, new.appendingPathComponent(name))
        XCTAssertTrue(phone.host.updates.isEmpty)
    }

    /// The book's checksum alone can't tell the host that it still needs to read the picture descriptions
    /// it received just before a stop. They change the words of the book without changing its source (FU109).
    func testAStopBeforeSavingDoesNotLeaveTheOldDescriptionsInTheText() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":2,\"described\":\"the receipts\"}", as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        let saved = world.phone.host.library
        world.phone.host.savesRows = false
        await sync(world.phone)
        XCTAssertEqual(world.phone.host.updates.first?.changedPaths, [Name.descriptions])

        let phone = try restartPhone(of: world, with: saved)
        await sync(phone)
        let update = try XCTUnwrap(phone.host.updates.first)
        XCTAssertFalse(update.changedContent)
        XCTAssertTrue(update.readsTextAgain(ofAudiobook: false))
        XCTAssertFalse(update.readsTextAgain(ofAudiobook: true))
        await sync(phone)
        XCTAssertEqual(phone.host.updates.count, 1)
    }

    /// A new device downloads a book whose text in the sync folder is damaged for good, no device having those bytes any
    /// more (B275). The book comes, and reads as whole. When a person had changed that text and nothing else brings the
    /// change, the listener hears of it, once, and not of a text that was only read from the book. Where the text is whole,
    /// the change goes into the file it travels in, for this device's first reading and the other devices.
    func testABookWithADamagedTextComesAndALostEditIsSaid() async throws {
        for (isEdited, isDamaged) in [(false, true), (true, true), (true, false)] {
            let world = try await makeWorld()
            let digestOfEdit = FingerprintHasher.md5.digestOfData(Data("The text as the Mac has it now.".utf8))
            let edit = EditedText(cacheDigest: digestOfEdit, takenAt: Date(timeIntervalSince1970: 1_600_000_000))
            try BookInfo(state: BookState(editedText: isEdited ? edit : nil)).save(to: world.macPackage)
            try write("The text as the Mac has it now.", as: Name.text, in: world.macPackage)
            try write("{\"pictures\":2}", as: Name.descriptions, in: world.macPackage)
            await sync(world.mac)
            let books = try storeFolder(world.folder).bookFolder(world.bookID)
            let digest = try FileDigest.sha256(of: world.macPackage.appendingPathComponent(Name.text))
            if isDamaged { try Data("cut".utf8).write(to: books.appendingPathComponent(digest + ".md")) }

            let drive = world.folder.deletingLastPathComponent()
            let new = try makeDevice("Another Mac", in: drive.deletingLastPathComponent(), drive: drive)
            try await new.center.join(world.folder)
            await new.center.waitUntilIdle()
            await sync(new)
            let package = new.host.syncPackage(of: try XCTUnwrap(new.host.library.books.first { $0.id == world.bookID }))
            XCTAssertTrue(StoreFetch.isMissingFiles(package.url))
            let before = new.spoken.lines
            try await new.center.fetchBook(package) { _ in }
            XCTAssertFalse(StoreFetch.isMissingFiles(package.url))
            XCTAssertEqual(text(of: Name.book, in: package.url), "The book, as it was first imported.")
            XCTAssertEqual(text(of: Name.descriptions, in: package.url), "{\"pictures\":2}")
            XCTAssertEqual(text(of: Name.text, in: package.url) == nil, isDamaged, "a damaged text isn't taken")
            XCTAssertEqual(EditedTextTravel.read(in: package.url)?.digest, isDamaged ? nil : digestOfEdit)
            XCTAssertEqual(
                Array(new.spoken.lines.dropFirst(before.count)),
                isEdited && isDamaged ? [SyncWording.missesEditedText(bookTitle: "A Book")] : []
            )

            // Its own reading is nothing to send, and the other devices take nothing from it. Only a change it found goes up.
            try write("What the new Mac reads.", as: Name.text, in: package.url)
            let versions = manifests(world).count
            await sync(new)
            await sync(world.mac)
            XCTAssertEqual(manifests(world).count, versions + (isDamaged ? 0 : 1))
            XCTAssertEqual(EditedTextTravel.read(in: world.macPackage)?.digest, isDamaged ? nil : digestOfEdit)
            XCTAssertEqual(text(of: Name.text, in: world.macPackage), "The text as the Mac has it now.")
        }
    }

    /// B37 itself: picture descriptions written on the Mac after the book's first upload reach the iPhone,
    /// which keeps its own text; and then nothing more is uploaded or fetched, however often both sync.
    func testChangedDescriptionsReachTheOtherDevice() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 2, "the Mac uploaded the book's next version")
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}")
        XCTAssertEqual(text(of: Name.text, in: world.phonePackage), "The iPhone's own, longer reading of the same book.")
        XCTAssertEqual(world.phone.host.updates.map(\.changedPaths), [[Name.descriptions]])
        XCTAssertEqual(world.phone.host.updates.first?.changedContent, false, "the book's own file did not change")

        // Never a loop: both devices sync again and again, and nothing is uploaded or fetched.
        for _ in 0..<2 {
            await sync(world.mac)
            await sync(world.phone)
        }
        XCTAssertEqual(manifests(world).count, 2)
        XCTAssertEqual(world.phone.host.updates.count, 1)
        XCTAssertTrue(world.mac.host.updates.isEmpty)
    }

    /// The book's own file, replaced on the Mac (a reload, an edit of its audio), reaches the iPhone, and
    /// the host is told, so the row follows and the text is read again.
    func testAChangedBookFileReachesTheOtherDevice() async throws {
        let world = try await makeWorld()
        try write("The book, reloaded from its address with a new chapter.", as: Name.book, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, reloaded from its address with a new chapter.")
        XCTAssertEqual(world.phone.host.updates.map(\.changedContent), [true])
        XCTAssertEqual(world.phone.host.updates.first?.contentPath, Name.book)
        XCTAssertEqual(text(of: Name.text, in: world.phonePackage), "The iPhone's own, longer reading of the same book.", "the old text stays, to move the places from")
    }

    /// TextMouth was stopped after a download ended and before the library saved the row, which still has the
    /// placeholder's name. The next sync names the book's file in it, once, and what changed here meanwhile goes up.
    func testARowADownloadNeverNamedIsMendedAndItsBooksChangeGoesUp() async throws {
        let world = try await makeWorld()
        let row = try XCTUnwrap(world.phone.host.library.books.firstIndex { $0.id == world.bookID })
        world.phone.host.library.books[row].filePath = world.phonePackage.appendingPathComponent(SyncPlaceholder.defaultContentName).path
        try write("{\"segments\":[\"written on the iPhone\"]}", as: Name.transcript, in: world.phonePackage)
        // The first mends the row and uploads the change; the second sends what it recorded.
        for _ in 0..<2 { await sync(world.phone) }
        XCTAssertEqual(world.phone.host.updates.map(\.contentPath), [Name.book])
        XCTAssertEqual(world.phone.host.library.books[row].bookFileURL.lastPathComponent, Name.book)
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.transcript, in: world.macPackage), "{\"segments\":[\"written on the iPhone\"]}")
        XCTAssertEqual(manifests(world).count, 2)
    }

    /// A stopped save of an older TextMouth left a half-written EPUB beside the book, and it went up. An iPhone that
    /// downloaded the book after that opens it (B182). The next sync has its row name the book, and once the Mac has
    /// deleted the copy, the iPhone's goes too.
    func testAStoppedSavesCopyIsNotTheBookAndGoesFromBothDevices() async throws {
        let book = "Harbour.epub", copy = "0B5F0C3E-6D0A-4A58-9C1B-2F1D7C9E5A11.epub"
        let world = try await makeWorld(source: book)
        try write("Half of the book.", as: copy, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: copy, in: world.phonePackage), "Half of the book.")
        let row = try XCTUnwrap(world.phone.host.library.books.firstIndex { $0.id == world.bookID })
        world.phone.host.library.books[row].filePath = world.phonePackage.appendingPathComponent(copy).path
        await sync(world.phone)
        XCTAssertEqual(world.phone.host.library.books[row].bookFileURL.lastPathComponent, book)
        XCTAssertEqual(manifests(world).count, 2)

        // As the launch's sweep does.
        try deleteInTextMouth([copy], in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertNil(text(of: copy, in: world.phonePackage))
        XCTAssertEqual(text(of: book, in: world.phonePackage), "The book, as it was first imported.")
        XCTAssertEqual(world.phone.host.library.books[row].bookFileURL.lastPathComponent, book)
    }

    /// The book's first name in the tests of a listener's own edition, and that edition's, which is one that a stopped save
    /// gave its copy before 0.6.11.
    private enum EditionName {
        static let old = "Harbour.epub"
        static let own = "0B5F0C3E-6D0A-4A58-9C1B-2F1D7C9E5A11.epub"
    }

    /// An EPUB whose one chapter says `text`.
    private func epub(saying text: String) throws -> Data {
        let container = "<container><rootfiles><rootfile full-path=\"book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>"
        let file = try makeTemporaryZip(prefix: "sync-content", entries: [
            "META-INF/container.xml": Data(container.utf8), "book.opf": Data("<package/>".utf8), "chapter.xhtml": Data(text.utf8)
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        return try Data(contentsOf: file)
    }

    /// Another device joins `world` and downloads its book. The device, and the book's package there.
    private func addDevice(to world: World) async throws -> (device: Device, package: URL) {
        let drive = world.folder.deletingLastPathComponent()
        let device = try makeDevice("Another Mac", in: drive.deletingLastPathComponent(), drive: drive)
        try await device.center.join(world.folder)
        await device.center.waitUntilIdle()
        await sync(device)
        return (device, try await download(world.bookID, on: device, from: world.folder))
    }

    /// The EPUBs in `package` and what each holds, by name, without the copies kept beside them.
    private func epubs(in package: URL) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path).filter { $0.hasSuffix(".epub") }
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: package.appendingPathComponent($0))) })
    }

    /// A listener's own edition can be named as such a copy is. Here it takes the book's place on the Mac, as Replace
    /// Existing does, while the old file is changed on the iPhone. The device that syncs second meets the other's file with
    /// its own change not sent yet, so its file stays the book (B161), and every device opens that one, one that downloads
    /// the book later too. The other file is a kept copy on both of the first two (FU104), which their lists show, and
    /// which the launch's sweep of such copies (B182) leaves alone, as it does the edition.
    func testAnEditionNamedLikeSuchACopyIsStillOpened() async throws {
        for isMacFirst in [true, false] {
            let world = try await makeWorld(source: EditionName.old, content: epub(saying: "The first edition."))
            let edition = try epub(saying: "The second edition."), mended = try epub(saying: "The first edition, mended on the iPhone.")
            let own = world.macPackage.appendingPathComponent(EditionName.own)
            try edition.write(to: own)
            try deleteInTextMouth([EditionName.old], replacedBy: EditionName.own, in: world.macPackage)
            world.mac.host.library.books[0].filePath = own.path
            try mended.write(to: world.phonePackage.appendingPathComponent(EditionName.old))
            for _ in 0..<2 {
                for device in isMacFirst ? [world.mac, world.phone] : [world.phone, world.mac] { await sync(device) }
            }
            let later = try await addDevice(to: world)

            let order = isMacFirst ? "the Mac synced first" : "the iPhone synced first"
            let name = isMacFirst ? EditionName.old : EditionName.own, book = isMacFirst ? mended : edition
            let devices = [(world.mac, world.macPackage), (world.phone, world.phonePackage), later]
            for (device, package) in devices {
                XCTAssertEqual(device.host.library.books.map(\.bookFileURL.lastPathComponent), [name], order)
                XCTAssertEqual(try epubs(in: package), [name: book], order)
                let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
                XCTAssertEqual(
                    EPUBParser.removeLeftovers(among: names, ofSavesOf: package.appendingPathComponent(name), changedBefore: .distantFuture), [], order
                )
            }
            // No edition is lost: the one not in use is whole on the device that was asked to take it and on the one that
            // made it, and each tells of it once.
            let copies = try devices.map { device, package in
                try PhoneKeptCopy.list(in: package).filter { $0.kind == .download }.map { try Data(contentsOf: $0.id) }
            }
            let lost = isMacFirst ? edition : mended
            XCTAssertEqual(copies, [[lost], [lost], []], order)
            XCTAssertEqual(devices.map { $0.0.host.updates.filter(\.keptBothFiles).map(\.usesOwnFile) }, isMacFirst ? [[false], [true], []] : [[true], [false], []], order)
        }
    }

    /// Two changes that met under TextMouth 0.6.10 left both files in the package. What the two hold tells that neither is
    /// such a copy, so every device opens the edition and keeps the old file beside it, as they did then.
    func testAnEditionLeftBesideTheOldFileIsStillOpened() async throws {
        let world = try await makeWorld(source: EditionName.old, content: epub(saying: "The first edition."))
        let files = try [EditionName.own: epub(saying: "The second edition."), EditionName.old: epub(saying: "The first edition, mended on the iPhone.")]
        for (name, data) in files { try data.write(to: world.macPackage.appendingPathComponent(name)) }
        world.mac.host.library.books[0].filePath = world.macPackage.appendingPathComponent(EditionName.own).path
        for device in [world.mac, world.phone] { await sync(device) }
        let later = try await addDevice(to: world)
        for (device, package) in [(world.mac, world.macPackage), (world.phone, world.phonePackage), later] {
            XCTAssertEqual(try epubs(in: package), files)
            XCTAssertEqual(device.host.library.books.map(\.bookFileURL.lastPathComponent), [EditionName.own])
            XCTAssertEqual(try keptFileNames(in: package), [])
        }
    }

    /// Redo Text Extraction, a re-read in another encoding, and a saved place change only the text and the
    /// record, which each device keeps for itself: nothing is uploaded, and nothing is fetched or read again.
    func testATextCacheOrRecordChangeUploadsNothing() async throws {
        let world = try await makeWorld()
        try write("The Mac's reading of the book, extracted again by a newer reader.", as: Name.text, in: world.macPackage)
        try write("{\"title\":\"A Book\",\"place\":4321}", as: Name.record, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(manifests(world).count, 1, "no new version of the book")
        XCTAssertTrue(world.phone.host.updates.isEmpty)
        XCTAssertEqual(text(of: Name.text, in: world.phonePackage), "The iPhone's own, longer reading of the same book.")
    }

    /// A book open on the iPhone keeps its files while it is open, as Replace Existing leaves a book in
    /// use alone; the change lands at the first sync after it is closed, with nothing new to read.
    func testAChangeWaitsWhileTheBookIsInUse() async throws {
        let world = try await makeWorld()
        world.phone.host.busy = [world.bookID]
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":1}", "untouched while the book is open")
        XCTAssertTrue(world.phone.host.updates.isEmpty)
        world.phone.host.busy = []
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}")
    }

    /// The book is free when the iPhone's update looks, and open by the time its new files are here: nothing
    /// moves in under the reader, and the change lands at the first sync after the book is closed.
    func testAChangeWaitsWhenTheBookIsOpenedWhileItsFilesArrive() async throws {
        let world = try await makeWorld()
        let held = StoreFetch.pointer(in: world.phonePackage)?.manifest
        let described = "{\"pictures\":2,\"described\":\"a harbour at dusk\"}"
        try write(described, as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        // One look finds the book free: the one before the fetch.
        world.phone.host.freeForLooks = 1
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":1}", "the book was opened while its files arrived")
        XCTAssertTrue(world.phone.host.updates.isEmpty)
        XCTAssertEqual(StoreFetch.pointer(in: world.phonePackage)?.manifest, held, "the package still names the version it holds")
        world.phone.host.freeForLooks = nil
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), described)
        XCTAssertEqual(world.phone.host.updates.count, 1)
    }

    /// A book in use on the device that changed it is not uploaded until it is free: a file half written
    /// is never a version of the book.
    func testAChangedBookInUseIsUploadedOnceItIsFree() async throws {
        let world = try await makeWorld()
        world.mac.host.busy = [world.bookID]
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 1)
        world.mac.host.busy = []
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 2)
    }

    /// The Mac's TextMouth of `world`, started again over a stand-in for the same folder that a test can act on.
    private func restartMac(
        of world: World, now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 1_700_000_000) }
    ) throws -> (mac: Device, folder: SyncTestDrive) {
        let folder = SyncTestDrive(root: world.folder)
        let mac = try makeDevice(
            "Mac", in: world.mac.dataDirectory.deletingLastPathComponent(), drive: world.folder.deletingLastPathComponent(),
            preferences: world.mac.preferences, dataDirectory: world.mac.dataDirectory, library: world.mac.host.library,
            makeAccess: { _ in folder }, now: now
        )
        return (mac, folder)
    }

    /// Imports a book holding `text` on `device`, and returns its ID.
    private func importBook(_ text: String, on device: Device) throws -> UUID {
        let id = UUID()
        let package = device.host.libraryDirectory.appendingPathComponent("\(id.uuidString).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try write(text, as: Name.book, in: package)
        device.host.library.books.append(Book(
            id: id, title: "Imported", author: "Test Fixture", format: .txt,
            filePath: package.appendingPathComponent(Name.book).path, md5Hash: "sync-content-\(id.uuidString)",
            folderPath: "", dateAdded: Date(timeIntervalSince1970: 1_600_000_100), tmbDirectoryName: package.lastPathComponent
        ))
        return id
    }

    /// The package of the book `id` on `device`, wherever its row says it is now.
    private func package(of id: UUID, on device: Device) throws -> URL {
        let row = try XCTUnwrap(device.host.bookByID(id))
        return device.host.syncPackage(of: row).url
    }

    /// Makes the package that is to replace the one of the book `id`, holding the file `edition`, as Replace Existing does:
    /// with the old one's pointer.
    private func makeReplacement(of id: UUID, by edition: String, on device: Device) throws -> URL {
        let new = device.host.libraryDirectory.appendingPathComponent("Replaced \(id.uuidString).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try write("Another edition.", as: edition, in: new)
        try handOn(StoreFetch.pointer(in: package(of: id, on: device)), to: new)
        return new
    }

    /// Puts the package at `new` in the place of the one of the book `id`, as the library's commit does.
    private func commitReplacement(of id: UUID, by edition: String, at new: URL, on device: Device, removingOld: Bool = true) throws {
        if removingOld { try FileManager.default.removeItem(at: package(of: id, on: device)) }
        let index = try XCTUnwrap(device.host.library.books.firstIndex { $0.id == id })
        device.host.library.books[index].tmbDirectoryName = new.lastPathComponent
        device.host.library.books[index].filePath = new.appendingPathComponent(edition).path
    }

    /// Moves the package of the book `id` to the library's folder `folder`, as the Move command does: under its own name.
    private func move(_ id: UUID, toFolder folder: String, on device: Device) throws {
        let index = try XCTUnwrap(device.host.library.books.firstIndex { $0.id == id })
        let old = try package(of: id, on: device), file = device.host.library.books[index].bookFileURL.lastPathComponent
        device.host.library.books[index].folderPath = folder
        let new = try package(of: id, on: device)
        try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: old, to: new)
        device.host.library.books[index].filePath = new.appendingPathComponent(file).path
    }

    /// Replace Existing while the old files' copy is still on its way up. Recorded once it was there, that copy came
    /// back as the book on both devices; and after a book's first copy no pointer tracked the new files, which never
    /// went up at all.
    func testACopyOfFilesReplacedMeanwhileIsNotRecorded() async throws {
        let world = try await makeWorld()
        let (mac, folder) = try restartMac(of: world)
        let imported = try importBook("A book imported a moment ago.", on: mac)
        try write("The book, with one chapter more.", as: Name.book, in: world.macPackage)
        folder.setUpload(.uploading)
        await sync(mac)
        XCTAssertEqual(manifests(world).count, 2, "the book's next version is copied, and on its way up")

        let edition = "Another Edition.txt"
        for id in [world.bookID, imported] {
            try commitReplacement(of: id, by: edition, at: makeReplacement(of: id, by: edition, on: mac), on: mac)
        }
        folder.setUpload(.uploaded)
        // The first lets go of the two copies and copies the new files; the second sends what it recorded.
        await sync(mac)
        await sync(mac)
        await sync(world.phone)
        for id in [world.bookID, imported] {
            let replaced = try package(of: id, on: mac)
            XCTAssertNil(text(of: Name.book, in: replaced), "the old file came back")
            let sent = StoreFetch.pointer(in: replaced)
            XCTAssertEqual(sent?.files.filter { $0.role == "content" }.map(\.path), [edition])
            let there = try package(of: id, on: world.phone)
            XCTAssertEqual(StoreFetch.pointer(in: there)?.manifest, sent?.manifest, "the iPhone names the version that was replaced")
        }
        XCTAssertNil(text(of: Name.book, in: world.phonePackage))
        XCTAssertEqual(text(of: edition, in: world.phonePackage), "Another edition.")
        XCTAssertEqual(world.phone.host.updates.last?.contentPath, edition)
    }

    /// A book's file is damaged in the sync folder, and the Mac has the book whole. A new device can't download it until the
    /// Mac has sent the file again, which TextMouth does once after launch and with Sync Now, and not at every sync, which
    /// would list each book's folder (B259). The book's version stays the same, so no device has anything to take.
    func testTheMacSendsADamagedCopyAgain() async throws {
        let world = try await makeWorld(), drive = world.folder.deletingLastPathComponent()
        let blob = try blobName(of: world.macPackage)
        let copy = world.folder.appendingPathComponent("Books/\(world.bookID.uuidString.lowercased())/\(blob)")
        let whole = try Data(contentsOf: copy)
        let new = try makeDevice("New Mac", in: world.mac.dataDirectory.deletingLastPathComponent(), drive: drive)
        try await new.center.join(world.folder)
        await new.center.waitUntilIdle()

        try whole.prefix(9).write(to: copy)
        do {
            _ = try await download(world.bookID, on: new, from: world.folder)
            XCTFail("a damaged file was taken for the book's")
        } catch { XCTAssertEqual(error as? SyncProblem, .damaged(file: blob)) }
        await sync(world.mac)
        XCTAssertEqual(try Data(contentsOf: copy), whole.prefix(9), "looked for at every sync")

        world.mac.center.syncNow()
        await world.mac.center.waitUntilIdle()
        await world.mac.center.waitUntilBackupEnds()
        XCTAssertEqual(try Data(contentsOf: copy), whole)
        let package = try await download(world.bookID, on: new, from: world.folder)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(Name.book)), whole)

        try whole.prefix(9).write(to: copy)
        let (mac, _) = try restartMac(of: world)
        await sync(mac)
        XCTAssertEqual(try Data(contentsOf: copy), whole, "not looked for after launch")
        await sync(world.phone)
        XCTAssertEqual(manifests(world).count, 1)
        XCTAssertTrue(world.phone.host.updates.isEmpty)

        // The backup passes an open book by, and its copy of one with something new leaves out the files there by name.
        for isOpen in [true, false] {
            try whole.prefix(9).write(to: copy)
            try write("{\"segments\":[]}", as: Name.transcript, in: world.macPackage)
            let (mac, folder) = try restartMac(of: world)
            mac.host.busy = isOpen ? [world.bookID] : []
            folder.setArrivesWhenRead(true)
            await sync(mac)
            XCTAssertEqual(try Data(contentsOf: copy), whole, "not looked for in \(isOpen ? "an open book" : "a book that changed")")
        }
    }

    /// The name of the copy that the sync folder has of the file of the book whose package is `package`.
    private func blobName(of package: URL) throws -> String {
        try XCTUnwrap(StoreFetch.pointer(in: package)?.files.first { $0.path == Name.book }).manifestEntry.blob
    }

    /// A damaged copy that can't be read now is looked at again after ten minutes, then after twenty, however many syncs come
    /// between: each look waits for that copy and lists every book's folder (B259). Sync Now looks at once.
    func testADamagedCopyThatCantBeReadIsLookedAtLessAndLess() async throws {
        let world = try await makeWorld(), blob = try blobName(of: world.macPackage)
        let copy = world.folder.appendingPathComponent("Books/\(world.bookID.uuidString.lowercased())/\(blob)")
        let whole = try Data(contentsOf: copy)
        try whole.prefix(9).write(to: copy)
        let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
        let (mac, folder) = try restartMac(of: world, now: { clock.withLock { $0 } })
        folder.setBusy(blob)
        await sync(mac)

        /// How often the copy is read in the syncs `minutes` after the last ones.
        func looks(after minutes: TimeInterval, asked: Bool = false) async -> Int {
            let before = folder.readNames.filter { $0 == blob }.count
            clock.withLock { $0 += minutes * 60 }
            if asked { mac.center.syncNow() }
            await sync(mac)
            return folder.readNames.filter { $0 == blob }.count - before
        }
        // Due 10 minutes after the launch, then 20 after minute 11.
        var made: [Int] = []
        for minutes: TimeInterval in [3, 8, 3, 18] { made.append(await looks(after: minutes)) }
        XCTAssertEqual(made, [0, 1, 0, 1])
        let asked = await looks(after: 1, asked: true)
        XCTAssertEqual(asked, 1)

        folder.setBusy(blob, false)
        _ = await looks(after: 24 * 60)
        XCTAssertEqual(try Data(contentsOf: copy), whole)
        let done = await looks(after: 24 * 60)
        XCTAssertEqual(done, 0, "looked at again once it was whole")
    }

    /// Where the listed sizes are wrong of copies that are whole, one download shows it, and not one for each book (B259).
    func testAListingWithWrongSizesCostsOneDownload() async throws {
        let world = try await makeWorld()
        let second = try importBook("A second book.", on: world.mac)
        await sync(world.mac)
        let book = try XCTUnwrap(world.mac.host.library.books.first { $0.id == second })
        let blobs = try [world.macPackage, world.mac.host.syncPackage(of: book).url].map(blobName)
        let (mac, folder) = try restartMac(of: world)
        folder.setArrivesWhenRead(true)
        for blob in blobs { folder.setListedSize(3, of: blob); folder.setNotDownloaded(blob) }

        await sync(mac)
        XCTAssertEqual(folder.readNames.filter(blobs.contains).count, 1)
        XCTAssertEqual(folder.copiedNames.filter(blobs.contains), [])
    }

    /// Replace Existing on another Mac, which has the book only as a placeholder, while its sync is off. The new file reaches
    /// the Mac with the next syncs, and the Mac's descriptions stay in the book on both. While the sync folder's own list
    /// of its files can't be read, the status names the book instead (B255).
    func testABookReplacedBeforeItsDownloadReachesTheOtherDevice() async throws {
        let world = try await makeWorld(), id = world.bookID, edition = "Another Edition.txt"
        let later = try makeDevice(
            "Another Mac", in: world.mac.dataDirectory.deletingLastPathComponent(), drive: world.folder.deletingLastPathComponent()
        )
        try await later.center.join(world.folder)
        await later.center.waitUntilIdle()
        XCTAssertTrue(StoreFetch.isMissingFiles(try package(of: id, on: later)))
        try commitReplacement(of: id, by: edition, at: makeReplacement(of: id, by: edition, on: later), on: later)

        let list = world.folder.appendingPathComponent("Books", isDirectory: true)
            .appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
            .appendingPathComponent(try XCTUnwrap(manifests(world).first))
        let whole = try Data(contentsOf: list)
        try FileManager.default.removeItem(at: list)
        await sync(later)
        XCTAssertEqual(later.center.status.booksNotCopied, ["A Book"])
        try whole.write(to: list)
        for device in [later, world.mac, later] { await sync(device) }

        XCTAssertEqual(later.center.status.booksNotCopied, [])
        XCTAssertEqual(world.mac.host.bookByID(id)?.bookFileURL.lastPathComponent, edition)
        XCTAssertEqual(text(of: edition, in: world.macPackage), "Another edition.")
        XCTAssertNil(text(of: Name.book, in: world.macPackage))
        XCTAssertEqual(text(of: Name.descriptions, in: world.macPackage), "{\"pictures\":1}")
        let new = try package(of: id, on: later)
        XCTAssertEqual(text(of: edition, in: new), "Another edition.")
        XCTAssertEqual(StoreFetch.pointer(in: new)?.files.filter { !$0.onThisDevice }.map(\.path), [Name.descriptions], "a download brings it")
    }

    /// Replace Existing at the very moment the old files' copy is recorded. The new package named the version before that
    /// copy, so the next sync took the copy for another device's: the old file came back beside the new one on every
    /// device, and the row named the old one (B173). A copy recorded a moment earlier stops the replacement instead
    /// (`DuplicateReplacement.Preparation.isCurrent(for:)`).
    func testAReplacementAsTheOldCopyIsRecordedStays() async throws {
        let edition = "Another Edition.txt"
        let world = try await makeWorld(), id = world.bookID
        let (mac, folder) = try restartMac(of: world)
        try write("The book, with one chapter more.", as: Name.book, in: world.macPackage)
        folder.setUpload(.uploading)
        await sync(mac)
        let new = try makeReplacement(of: id, by: edition, on: mac)
        folder.setUpload(.uploaded)
        mac.host.afterLookup = {
            do { try self.commitReplacement(of: id, by: edition, at: new, on: mac) } catch { XCTFail("\(error)") }
        }
        await sync(mac)
        XCTAssertNil(mac.host.afterLookup, "the replacement fell between the question and the record")
        await sync(mac)
        await sync(mac)
        await sync(world.phone)
        let there = try package(of: id, on: world.phone)
        XCTAssertNil(text(of: Name.book, in: new), "the old file came back")
        XCTAssertEqual(mac.host.bookByID(id)?.bookFileURL.lastPathComponent, edition)
        XCTAssertEqual(StoreFetch.pointer(in: new)?.files.filter { $0.role == "content" }.map(\.path), [edition])
        XCTAssertFalse(StoreFetch.isMissingFiles(new), "the replaced file counts as missing")
        XCTAssertNil(text(of: Name.book, in: there), "the old file stayed on the other device")
        XCTAssertEqual(text(of: edition, in: there), "Another edition.")
    }

    /// Replace Existing on the iPhone just as the Mac's version moves into the old package. The row, which named the new
    /// package by then, was given the name of the Mac's file, which that package lacks: the book could not be opened
    /// (B227). It keeps its file, and the next sync brings the Mac's version to the new package.
    func testAReplacementAsAnotherVersionMovesInKeepsItsFile() async throws {
        let world = try await makeWorld(), id = world.bookID
        try commitReplacement(of: id, by: "Mac Edition.txt", at: makeReplacement(of: id, by: "Mac Edition.txt", on: world.mac), on: world.mac)
        await sync(world.mac)
        let edition = "iPhone Edition.txt"
        let new = try makeReplacement(of: id, by: edition, on: world.phone)
        world.phone.host.asFilesMoveIn = {
            // The old package stays where the update is at work, as one on its way to the Trash does.
            do { try self.commitReplacement(of: id, by: edition, at: new, on: world.phone, removingOld: false) } catch { XCTFail("\(error)") }
        }
        world.phone.center.moment(.active)
        await world.phone.center.waitUntilIdle()
        XCTAssertNil(world.phone.host.asFilesMoveIn, "the replacement came as the files moved in")
        XCTAssertNotNil(text(of: "Mac Edition.txt", in: world.phonePackage), "the update went on in the old package")
        XCTAssertEqual(world.phone.host.bookByID(id)?.bookFileURL, new.appendingPathComponent(edition))

        for _ in 0..<2 {
            await sync(world.phone)
            await sync(world.mac)
        }
        let opened = try [world.phone, world.mac].map { device in
            try String(contentsOf: try XCTUnwrap(device.host.bookByID(id)).bookFileURL, encoding: .utf8)
        }
        XCTAssertEqual(opened[0], opened[1], "both devices open the same edition")
    }

    /// The book is moved to a folder at the moment its new files are all in. Its package is the same one, so the library
    /// learns of the version: left out, the row would keep the old file's checksum and text for good, since the next sync
    /// finds the package up to date (B227).
    func testABookMovedAsAnotherVersionEndsMovingInIsUpdated() async throws {
        let world = try await makeWorld(), id = world.bookID
        let newest = "The book, with one chapter more."
        try write(newest, as: Name.book, in: world.macPackage)
        await sync(world.mac)
        let before = StoreFetch.storedPointer(in: world.phonePackage)?.manifest
        world.phone.host.asFilesMoveIn = {
            // The files move in off the main thread, which waits here for the pointer that ends the update.
            let deadline = Date(timeIntervalSinceNow: 20)
            while StoreFetch.storedPointer(in: world.phonePackage)?.manifest == before, Date() < deadline { usleep(1_000) }
            do { try self.move(id, toFolder: "Novels", on: world.phone) } catch { XCTFail("\(error)") }
        }
        await sync(world.phone)
        XCTAssertNil(world.phone.host.asFilesMoveIn, "the book moved as the files came in")
        let moved = try package(of: id, on: world.phone)
        XCTAssertNotEqual(moved, world.phonePackage)
        XCTAssertEqual(text(of: Name.book, in: moved), newest)
        XCTAssertEqual(world.phone.host.updates.map(\.changedContent), [true], "the library was told of the new file, once")
    }

    /// A book replaced while sync is off goes up once this device joins its folder again: the new package has the old
    /// one's pointer, as `DuplicateReplacement` hands it on. Without it the other device kept the old file for good (B238).
    func testABookReplacedWhileSyncIsOffGoesUpOnceItIsOnAgain() async throws {
        let world = try await makeWorld(), id = world.bookID
        world.mac.center.stop()
        XCTAssertFalse(SyncActivity.isOn)
        let edition = "Another Edition.txt"
        try commitReplacement(of: id, by: edition, at: makeReplacement(of: id, by: edition, on: world.mac), on: world.mac)
        try await world.mac.center.join(world.folder)
        await world.mac.center.waitUntilIdle()
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: edition, in: world.phonePackage), "Another edition.")
        XCTAssertNil(text(of: Name.book, in: world.phonePackage), "the old file went with it")
        XCTAssertEqual(world.phone.host.bookByID(id)?.bookFileURL.lastPathComponent, edition)
        let replaced = try package(of: id, on: world.mac)
        XCTAssertNil(text(of: Name.book, in: replaced), "and never came back")
        XCTAssertEqual(manifests(world).count, 2)
    }

    /// TextMouth is stopped right after it recorded the Mac's version, before the package's pointer names it. The book,
    /// edited again before the next sync, was changed on one device only: nobody is told of two, and no copy is kept (B236).
    func testAnEditAfterAStopThatCutAnUploadShortIsNoConflict() async throws {
        let world = try await makeWorld()
        let (mac, folder) = try restartMac(of: world)
        try write("The book, with one chapter more.", as: Name.book, in: world.macPackage)
        folder.setUpload(.uploading)
        await sync(mac)
        folder.setUpload(.uploaded)
        // The step after the record lists the package's files, which it can't while a link is among them.
        let link = world.macPackage.appendingPathComponent("link.txt")
        mac.host.afterLookup = {
            do { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: world.folder) } catch { XCTFail("\(error)") }
        }
        mac.center.moment(.active)
        await mac.center.waitUntilIdle()
        await mac.center.waitUntilBackupEnds()
        try FileManager.default.removeItem(at: link)
        let stopped = StoreFetch.pointer(in: world.macPackage)
        let recorded = try XCTUnwrap(stopped?.recording?.manifest, "the pointer doesn't say which version was being recorded")
        XCTAssertNotEqual(stopped?.manifest, recorded, "the pointer still names the version before it")
        // The version's list left this Mac once it was uploaded. iCloud brings it back when it is read; this drive doesn't.
        folder.setNotDownloaded(recorded, false)

        let newest = "The book, with two chapters more."
        try write(newest, as: Name.book, in: world.macPackage)
        await sync(mac)
        await sync(mac)
        await sync(world.phone)
        XCTAssertEqual(try keptFileNames(in: world.macPackage), [])
        XCTAssertFalse(mac.host.updates.contains(where: \.keptBothFiles))
        XCTAssertNil(StoreFetch.pointer(in: world.macPackage)?.recording)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), newest)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), newest)
        XCTAssertEqual(manifests(world).count, 3)
    }

    /// A book is edited while others are copied before it, which can take hours. The checksum of its new file goes up with
    /// it: with the old one, Find Duplicate Books would take it on the other device for a copy of a book that holds the
    /// old file (B218).
    func testABookEditedBeforeItsTurnGoesUpWithItsNewChecksum() async throws {
        let world = try await makeWorld()
        let (mac, folder) = try restartMac(of: world)
        let first = try importBook("Short.", on: mac)
        let second = try importBook("A longer book, copied after the short one.", on: mac)
        let file = try package(of: second, on: mac).appendingPathComponent(Name.book)
        let host = mac.host
        folder.atNextListing(of: first.uuidString.lowercased()) {
            // As in the test below, never on the main thread.
            guard !Thread.isMainThread else { return }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let index = host.library.books.firstIndex(where: { $0.id == second }) else { return }
                    try? Data("The longer book, edited meanwhile.".utf8).write(to: file)
                    host.library.books[index].md5Hash = "sync-content-edited"
                }
            }
        }
        await sync(mac)
        XCTAssertEqual(mac.host.bookByID(second)?.md5Hash, "sync-content-edited", "it was edited while the first book was copied")
        await sync(world.phone)
        XCTAssertEqual(world.phone.host.bookByID(second)?.md5Hash, "sync-content-edited")
        let package = try await download(second, on: world.phone, from: world.folder)
        XCTAssertEqual(text(of: Name.book, in: package), "The longer book, edited meanwhile.")
    }

    /// A book moved to another folder, or replaced, while others are copied before it: its turn finds nothing where the
    /// scan saw it. That refused the book until the next launch; the sync after it copies the book from where it is.
    func testABookMovedBeforeItsTurnGoesUpAtTheNextSync() async throws {
        let world = try await makeWorld()
        let (mac, folder) = try restartMac(of: world)
        let first = try importBook("Short.", on: mac)
        let second = try importBook("A longer book, copied after the short one.", on: mac)
        let old = try package(of: second, on: mac)
        let host = mac.host
        folder.atNextListing(of: first.uuidString.lowercased()) {
            // The backup copies off the main thread. Were it ever on it, waiting for the main thread would never end.
            guard !Thread.isMainThread else { return }
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let index = host.library.books.firstIndex(where: { $0.id == second }) else { return }
                    let new = old.deletingLastPathComponent().appendingPathComponent("Moved.tmb", isDirectory: true)
                    try? FileManager.default.moveItem(at: old, to: new)
                    host.library.books[index].tmbDirectoryName = new.lastPathComponent
                    host.library.books[index].filePath = new.appendingPathComponent(Name.book).path
                }
            }
        }
        await sync(mac)
        let moved = try package(of: second, on: mac)
        XCTAssertEqual(moved.lastPathComponent, "Moved.tmb", "it moved while the first book was copied")
        XCTAssertNotNil(StoreFetch.pointer(in: moved), "the book went up from its new place")
        let short = try package(of: first, on: mac)
        XCTAssertNotNil(StoreFetch.pointer(in: short))
    }

    /// A file deleted just as the backup copies the book ends that one copy, not the book's uploads until the next
    /// launch: the sync after it finds the book as it is then, and uploads it (B38).
    func testABookWhoseFileIsDeletedAsItIsCopiedGoesUpAtTheNextSync() async throws {
        let world = try await makeWorld()
        let (mac, folder) = try restartMac(of: world)
        let described = "{\"pictures\":2,\"described\":\"a harbour at dusk\"}"
        try write(described, as: Name.descriptions, in: world.macPackage)
        try write("{\"segments\":[]}", as: Name.transcript, in: world.macPackage)
        let transcript = world.macPackage.appendingPathComponent(Name.transcript)
        folder.atNextListing(of: world.bookID.uuidString.lowercased()) { try? FileManager.default.removeItem(at: transcript) }
        await sync(mac)
        XCTAssertNil(text(of: Name.transcript, in: world.macPackage), "deleted as the book was copied")
        XCTAssertEqual(manifests(world).count, 2, "the second sync uploaded the book's next version")
        await sync(mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), described)
        XCTAssertNil(text(of: Name.transcript, in: world.phonePackage))
    }

    /// A track and the picture descriptions go missing on the Mac, as when someone deletes them in Finder or a restore
    /// leaves them out. The iPhone keeps both: no version goes up without them, not even with another change. The Mac's
    /// book isn't fully downloaded meanwhile, and a download brings them back (B203).
    func testAFileThatGoesMissingStaysOnTheOtherDevice() async throws {
        let world = try await makeWorld(), track = "second part.txt", transcript = "{\"segments\":[\"written on the Mac\"]}"
        try write("The second part.", as: track, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        for name in [track, Name.descriptions] { try FileManager.default.removeItem(at: world.macPackage.appendingPathComponent(name)) }
        try write(transcript, as: Name.transcript, in: world.macPackage)
        for _ in 0..<2 {
            await sync(world.mac)
            await sync(world.phone)
        }
        XCTAssertEqual(manifests(world).count, 2, "nothing went up")
        XCTAssertEqual(world.mac.host.booksAway.last, 1, "the library finds a book that isn't fully downloaded")

        _ = try await download(world.bookID, on: world.mac, from: world.folder)
        await sync(world.mac)
        await sync(world.phone)
        for package in [world.macPackage, world.phonePackage] {
            XCTAssertEqual(text(of: track, in: package), "The second part.")
            XCTAssertEqual(text(of: Name.descriptions, in: package), "{\"pictures\":1}")
            XCTAssertEqual(text(of: Name.transcript, in: package), transcript, "the other change follows")
        }
    }

    /// What TextMouth itself deletes goes from the other device too, also when the book's copy is on its way up just then
    /// (B38). A track that went missing beside it comes back all the same (B203).
    func testWhatTextMouthDeletesGoesFromTheOtherDevice() async throws {
        for isOnItsWay in [false, true] {
            let world = try await makeWorld(), told = "on its way: \(isOnItsWay)"
            let (mac, folder) = try restartMac(of: world)
            for track in ["2.txt", "3.txt"] { try write(track, as: track, in: world.macPackage) }
            if isOnItsWay { folder.setUpload(.uploading) }
            await sync(mac)
            await sync(world.phone)
            XCTAssertEqual(text(of: "2.txt", in: world.phonePackage), isOnItsWay ? nil : "2.txt")

            try write("2, edited", as: "2 edited.txt", in: world.macPackage)
            try deleteInTextMouth(["2.txt"], replacedBy: "2 edited.txt", in: world.macPackage)
            try FileManager.default.removeItem(at: world.macPackage.appendingPathComponent("3.txt"))
            folder.setUpload(.uploaded)
            await sync(mac)
            await sync(world.phone)
            XCTAssertEqual(text(of: "3.txt", in: world.phonePackage), "3.txt", told)

            _ = try await download(world.bookID, on: mac, from: world.folder)
            await sync(mac)
            await sync(world.phone)
            for package in [world.macPackage, world.phonePackage] {
                XCTAssertNil(text(of: "2.txt", in: package), told)
                XCTAssertEqual(text(of: "2 edited.txt", in: package), "2, edited", told)
                XCTAssertEqual(text(of: "3.txt", in: package), "3.txt", told)
            }
        }
    }

    /// A power cut on the iPhone leaves the book's file empty (B174). It never goes up, where it took the place of the
    /// good one on every device, and the library looks again in the same sync: the book says In Cloud, or downloads
    /// again where the iPhone keeps it.
    func testAFileAPowerCutEmptiedStaysOffTheOtherDevices() async throws {
        let world = try await makeWorld(content: PowerCut.whole)
        try PowerCut.emptied.strike(world.phonePackage.appendingPathComponent(Name.book))
        world.phone.host.booksAway = []
        world.phone.center.moment(.active)
        await world.phone.center.waitUntilIdle()
        await world.phone.center.waitUntilBackupEnds()
        XCTAssertEqual(world.phone.host.booksAway, [0, 1], "after the apply, and again once the backup found the file")
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 1, "nothing went up")
        XCTAssertEqual(try Data(contentsOf: world.macPackage.appendingPathComponent(Name.book)), PowerCut.whole)
    }

    /// A book that a power cut emptied before its first copy doesn't go up: recorded as the book's copy, it would keep
    /// another device's good one from ever going up. The status names it (FU94). With its file back, it goes up as any
    /// book does.
    func testABookEmptiedBeforeItsFirstCopyWaitsForItsFile() async throws {
        let world = try await makeWorld(), id = try importBook("A book imported a moment ago.", on: world.mac)
        let package = try package(of: id, on: world.mac), title = try XCTUnwrap(world.mac.host.bookByID(id)?.title)
        let file = package.appendingPathComponent(Name.book), whole = try Data(contentsOf: file)
        try PowerCut.emptied.strike(file)
        await sync(world.mac)
        XCTAssertNil(StoreFetch.pointer(in: package), "nothing of it went up")
        XCTAssertEqual(world.mac.center.status.booksEmptied, [title])
        try whole.write(to: file)
        await sync(world.mac)
        XCTAssertNotNil(StoreFetch.pointer(in: package))
        XCTAssertEqual(world.mac.center.status.booksEmptied, [])
    }

    /// One cut short is whole again after a sync, and nothing goes up. While the book is open, or was opened as the
    /// good copy came, it waits.
    func testAFileAPowerCutCutShortIsPutBackByTheSync() async throws {
        let world = try await makeWorld(content: PowerCut.whole), file = world.phonePackage.appendingPathComponent(Name.book)
        try PowerCut.cutShort.strike(file)
        // The backup's scan finds the book free, and its next look doesn't.
        world.phone.host.freeForLooks = 1
        await sync(world.phone)
        XCTAssertEqual(try Data(contentsOf: file), PowerCut.cutShort.left, "untouched while the book is open")
        XCTAssertEqual(manifests(world).count, 1)
        XCTAssertEqual(world.phone.center.status.booksNotCopied, [], "an open book only waits until it is closed")
        world.phone.host.freeForLooks = nil
        await sync(world.phone)
        XCTAssertEqual(try Data(contentsOf: file), PowerCut.whole)
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 1, "nothing went up")
        XCTAssertTrue(world.mac.host.updates.isEmpty)
    }

    /// On a connection that costs, or with the disk nearly full, no good copy is fetched unasked. The book waits, and
    /// nothing of it goes up, which the status says (FU94).
    func testAFileCutShortWaitsWhileItsGoodCopyMayNotBeFetched() async throws {
        let world = try await makeWorld(content: PowerCut.whole), file = world.phonePackage.appendingPathComponent(Name.book)
        try PowerCut.cutShort.strike(file)
        let costly = NetworkPathReport(isSatisfied: true, isExpensive: true), costless = NetworkPathReport(isSatisfied: true)
        for (connection, freeSpace, isPutBack) in [(costly, 100_000_000_000, false), (costless, StoreBackupBudget.reserve, false), (costless, 100_000_000_000, true)] {
            // The iPhone's TextMouth, started again.
            let phone = try makeDevice(
                "iPhone", in: world.phone.dataDirectory.deletingLastPathComponent(), drive: world.folder.deletingLastPathComponent(),
                preferences: world.phone.preferences, dataDirectory: world.phone.dataDirectory, library: world.phone.host.library,
                connection: connection, freeSpace: { freeSpace }
            )
            await sync(phone)
            XCTAssertEqual(try Data(contentsOf: file), isPutBack ? PowerCut.whole : PowerCut.cutShort.left)
            XCTAssertEqual(manifests(world).count, 1, "nothing went up")
            XCTAssertEqual(phone.center.status.booksNotCopied, isPutBack ? [] : [phone.host.bookByID(world.bookID)?.title])
        }
    }

    /// Two books changed on the Mac, and the iPhone's disk has room for either, not for both. One is taken, and the other
    /// waits until there is room again, which the status says (FU109). Each used to be compared with the room there was
    /// before the first (FU21).
    func testEachUpdateNeedsTheRoomThatTheOnesBeforeItLeft() async throws {
        let world = try await makeWorld()
        let other = try importBook("Another book.", on: world.mac)
        await sync(world.mac)
        await sync(world.phone)
        let otherPackage = try await download(other, on: world.phone, from: world.folder)
        let longer = String(repeating: "A longer edition. ", count: 200)
        try write(longer, as: Name.book, in: world.macPackage)
        try write(longer + "The end.", as: Name.book, in: package(of: other, on: world.mac))
        await sync(world.mac)

        let library = world.phone.host.libraryDirectory
        /// The bytes of every file in the iPhone's library.
        @Sendable func used() -> Int64 {
            let names = FileManager.default.enumerator(atPath: library.path)?.allObjects as? [String] ?? []
            return names.reduce(0) { $0 + StoreBackup.size(of: library.appendingPathComponent($1)) }
        }
        let before = used()
        for (room, taken) in [(Int64(5_000), 1), (100_000_000_000, 2)] {
            // The iPhone's TextMouth, started again.
            let phone = try makeDevice(
                "iPhone", in: world.phone.dataDirectory.deletingLastPathComponent(), drive: world.folder.deletingLastPathComponent(),
                preferences: world.phone.preferences, dataDirectory: world.phone.dataDirectory, library: world.phone.host.library,
                freeSpace: { StoreBackupBudget.reserve + room - (used() - before) }
            )
            await sync(phone)
            let editions = [world.phonePackage, otherPackage].map { text(of: Name.book, in: $0)?.hasPrefix(longer) }
            XCTAssertEqual(editions.filter { $0 == true }.count, taken)
            XCTAssertEqual(phone.center.status.updatesShortOfRoom, 2 - taken)
            if taken < 2 {
                phone.center.syncNow()
                await phone.center.waitUntilIdle()
                await phone.center.waitUntilBackupEnds()
                let device = SyncWording.thisDevice(isPhone: true)
                XCTAssertEqual(phone.spoken.lines.last, SyncWording.shortOfRoom(books: 2 - taken, device: device))
            }
        }
    }

    /// A shorter edition put in the package with its own, older date is no file cut short, even where it ends as one would
    /// (B174). It reaches the other device as any change does.
    func testAnOlderEditionStillReachesTheOtherDevice() async throws {
        let world = try await makeWorld(content: PowerCut.whole), edition = String(repeating: "The first edition, shorter.\n....", count: 128)
        XCTAssertEqual(edition.utf8.count, 4_096)
        try write(edition, as: Name.book, in: world.phonePackage)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: world.phonePackage.appendingPathComponent(Name.book).path
        )
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), edition)
        XCTAssertEqual(manifests(world).count, 2)
    }

    /// Both devices changed the book before either synced: each change stands on both, the store holds
    /// every version, and the devices come to rest.
    func testBothDevicesChangedTheBook() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.macPackage)
        try write("{\"segments\":[\"written on the iPhone\"]}", as: Name.transcript, in: world.phonePackage)
        await sync(world.mac)
        await sync(world.phone)
        await sync(world.mac)
        for package in [world.macPackage, world.phonePackage] {
            XCTAssertEqual(text(of: Name.descriptions, in: package), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}")
            XCTAssertEqual(text(of: Name.transcript, in: package), "{\"segments\":[\"written on the iPhone\"]}")
        }
        XCTAssertEqual(manifests(world).count, 3, "the first copy, the Mac's version, and the two together")
        for _ in 0..<2 {
            await sync(world.phone)
            await sync(world.mac)
        }
        XCTAssertEqual(manifests(world).count, 3, "at rest")
        XCTAssertEqual(world.mac.host.updates.count, 1)
        XCTAssertEqual(world.phone.host.updates.count, 1)
    }

    /// Both devices changed the book's own file before either had the other's change (B161), and the iPhone sent its change
    /// before the drive brought it the Mac's, or after. Either way both end with one of the two files, and the other is a
    /// kept copy on the device that had made it, which tells of it once. Where the iPhone was asked to take the Mac's while
    /// its own was in use, it has a copy as well, and tells of that (FU104). Nothing goes on being sent.
    func testBothDevicesChangedTheBooksFile() async throws {
        for isMacsChangeLate in [false, true] {
            let world = try await makeWorld()
            let devices = world.folder.appendingPathComponent("Devices", isDirectory: true)
            let aside = world.folder.deletingLastPathComponent().appendingPathComponent("On its way", isDirectory: true)
            let changes = ["The minutes, from the Mac.", "The minutes, from the iPhone."]
            try write(changes[0], as: Name.book, in: world.macPackage)
            try write(changes[1], as: Name.book, in: world.phonePackage)
            let known = Set(try FileManager.default.subpathsOfDirectory(atPath: devices.path))
            await sync(world.mac)
            // What the drive has yet to bring to the iPhone.
            let late = isMacsChangeLate ? try FileManager.default.subpathsOfDirectory(atPath: devices.path).filter { !known.contains($0) } : []
            XCTAssertEqual(late.isEmpty, !isMacsChangeLate)
            for path in late {
                let place = aside.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: devices.appendingPathComponent(path), to: place)
            }
            await sync(world.phone)
            for path in late { try FileManager.default.moveItem(at: aside.appendingPathComponent(path), to: devices.appendingPathComponent(path)) }
            for _ in 0..<2 {
                await sync(world.mac)
                await sync(world.phone)
            }

            let packages = [world.macPackage, world.phonePackage]
            let book = try XCTUnwrap(text(of: Name.book, in: world.macPackage))
            XCTAssertEqual(text(of: Name.book, in: world.phonePackage), book)
            XCTAssertTrue(changes.contains(book))
            let lost = changes.filter { $0 != book }
            XCTAssertEqual(try packages.flatMap(keptFiles(in:)), isMacsChangeLate ? lost : lost + lost)
            XCTAssertEqual(
                [world.mac, world.phone].flatMap(\.host.updates).filter(\.keptBothFiles).map(\.usesOwnFile), isMacsChangeLate ? [false] : [false, true]
            )
            XCTAssertEqual(manifests(world).count, 3, "the first copy and each device's version")
            await sync(world.mac)
            await sync(world.phone)
            XCTAssertEqual(manifests(world).count, 3, "at rest")
        }
    }

    /// The iPhone ran an older TextMouth when the Mac changed the book. It merged the Mac's record, and its record
    /// took the new version into its baseline (its projection was made from the registers' winner), without the
    /// files. A newer TextMouth then starts on that library: the package holds an older version than the one the
    /// iPhone is known to hold. It takes the Mac's version, and sends nothing back; before, it recorded its old
    /// version over the Mac's, and the Mac lost its descriptions.
    func testAnUpgradedDeviceTakesTheVersionItsOlderTextMouthOnlyRecorded() async throws {
        let world = try await makeWorld()
        let sandbox = world.phone.dataDirectory.deletingLastPathComponent()
        let drive = world.folder.deletingLastPathComponent()
        // One book needs the ordinary update, the other needs the older version's missed files. They
        // come in different parts of a sync. If neither fits, the listener must hear of both (FU109).
        let other = try importBook("A second book.", on: world.mac)
        await sync(world.mac)
        await sync(world.phone)
        let second = try await download(other, on: world.phone, from: world.folder)
        let revised = "A second edition of the other book."
        try write(revised, as: Name.book, in: package(of: other, on: world.mac))
        let described = "{\"pictures\":2,\"described\":\"a harbour at dusk\"}"
        try write(described, as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)

        // The older TextMouth reads the Mac's record and leaves the book's files as they are.
        world.phone.host.busy = [world.bookID, other]
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":1}")
        // Its record takes the winning content into the baseline, as its own.
        let storeID = try XCTUnwrap(SyncPreferences.storeID.read(from: world.phone.preferences))
        let files = SyncLocalFiles(
            syncFolder: world.phone.dataDirectory.appendingPathComponent(TextMouthPaths.syncFolderName, isDirectory: true), storeID: storeID
        )
        let winner = try XCTUnwrap(files.loadRegisters().entries[.book(world.bookID, .content)])
        var baseline = files.loadBaseline()
        baseline.absorb([winner])
        try files.saveBaseline(baseline)

        // The first run after the upgrade finds the disk full. Neither attempt cancels the other's count.
        let full = try makeDevice(
            "iPhone", in: sandbox, drive: drive, preferences: world.phone.preferences,
            dataDirectory: world.phone.dataDirectory, library: world.phone.host.library, freeSpace: { StoreBackupBudget.reserve }
        )
        await sync(full)
        XCTAssertEqual(full.center.status.updatesShortOfRoom, 2)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), "{\"pictures\":1}")
        XCTAssertEqual(text(of: Name.book, in: second), "A second book.")

        // The newer TextMouth starts on that library.
        let upgraded = try makeDevice(
            "iPhone", in: sandbox, drive: drive, preferences: world.phone.preferences,
            dataDirectory: world.phone.dataDirectory, library: world.phone.host.library
        )
        await sync(upgraded)
        XCTAssertEqual(upgraded.center.status.updatesShortOfRoom, 0)
        XCTAssertEqual(text(of: Name.book, in: second), revised)
        XCTAssertEqual(text(of: Name.descriptions, in: world.phonePackage), described, "the iPhone takes the version it was known to hold")
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.descriptions, in: world.macPackage), described, "the iPhone's old descriptions never went up")
        XCTAssertEqual(manifests(world).count, 2, "no version of the book was made on the iPhone")
    }

    /// Both the baseline and the pointer name the new version. An older
    /// iPhone kept the old bytes and digest. The first sync must notice
    /// this even before anyone changes the book again (B141).
    func testUpgradeRepairsTheSourceEvenWhenTheBaselineAndPointerAgree() async throws {
        let name = "content.md.notes.txt"
        let world = try await makeWorld(source: name)
        let package = world.phonePackage
        let original = try XCTUnwrap(text(of: name, in: package))
        let first = try XCTUnwrap(StoreFetch.pointer(in: package)?.files.first { $0.path == name })
        let revised = "The revised book the Mac sent."
        try write(revised, as: name, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: name, in: package), revised)

        // Leave the real registers and baseline in place. Recreate only
        // the files 0.6.10 would have left in the package.
        let file = package.appendingPathComponent(name)
        try write(original, as: name, in: package)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == name })
        pointer.files[index] = StorePointer.File(path: name, sha256: first.sha256, size: first.size,
                                                 modified: StoreFetch.modified(file), onThisDevice: true)
        try StoreFetch.write(pointer, in: package)
        world.phone.host.updates = []
        await sync(world.phone)
        XCTAssertEqual(text(of: name, in: package), revised)
        XCTAssertEqual(world.phone.host.updates.map(\.changedPaths), [[name]])
        XCTAssertEqual(manifests(world).count, 2)

        // An unrelated upload no longer undoes the Mac's revision.
        try write("A new description.", as: Name.descriptions, in: package)
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.descriptions, in: world.macPackage), "A new description.")
        XCTAssertEqual(text(of: name, in: world.macPackage), revised)
        XCTAssertEqual(manifests(world).count, 3)
    }

    /// An older TextMouth copied a book whose own file is named like a text cache, and was stopped before it recorded
    /// the copy: the pointer doesn't say that the file is the book's, and no device knows the book's content. This
    /// TextMouth checks the file against that copy, and then records the book. Without the check the backup would
    /// pass the book by at every sync, and no other device would ever get it (B141).
    func testACopyAnOlderTextMouthNeverRecordedIsCheckedAndGoesUp() async throws {
        let world = try await makeWorld()
        let host = world.mac.host
        let name = "content.md.notes.txt"
        let notes = "What was said at the meeting."
        var book = Book(title: "Notes", author: "Test Fixture", format: .txt, filePath: "", md5Hash: "sync-content-notes", tmbDirectoryName: "Notes.tmb")
        let package = host.syncPackage(of: book).url
        book.filePath = package.appendingPathComponent(name).path
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try write(notes, as: name, in: package)

        // The older TextMouth's copy: neither its manifest nor its pointer marks the file.
        let folder = try storeFolder(world.folder)
        let backup = StoreBackup(
            folder: folder, storeID: try XCTUnwrap(world.mac.center.storeID),
            staging: world.mac.dataDirectory.appendingPathComponent("OlderStaging", isDirectory: true)
        )
        var manifest = try backup.back(up: package, bookID: book.id, source: name).manifest
        for index in manifest.files.indices { manifest.files[index].cacheNamedSource = nil }
        let bytes = try SyncFormats.encode(manifest)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        pointer.manifest = StoreBackup.manifestName(for: bytes)
        for index in pointer.files.indices { pointer.files[index].cacheNamedSource = nil }
        try bytes.write(to: folder.bookFolder(book.id).appendingPathComponent(pointer.manifest))
        try StoreFetch.write(pointer, in: package)
        XCTAssertTrue(pointer.needsSourceCheck(in: package, source: name), "nothing says that the file is the book's")

        host.library.books.append(book)
        // One backup checks the copy, the next records it, and the run after that sends the record.
        for _ in 0..<2 { await sync(world.mac) }
        await sync(world.phone)
        let there = try await download(book.id, on: world.phone, from: world.folder)
        XCTAssertEqual(text(of: name, in: there), notes)
        XCTAssertEqual(text(of: name, in: package), notes)
        XCTAssertEqual(world.phone.host.library.books.first { $0.id == book.id }?.bookFileURL.lastPathComponent, name)
    }

    /// The iPhone's library is restored from a backup made before the Mac changed the book, onto another install:
    /// it takes a new identity, which knows no version of any book, and its files are the versions their pointers
    /// name. It takes the Mac's newer descriptions, and sends none of its old files back: the Mac keeps its change.
    func testARestoredLibraryTakesTheNewerVersion() async throws {
        let world = try await makeWorld()
        let sandbox = world.phone.dataDirectory.deletingLastPathComponent()
        let drive = world.folder.deletingLastPathComponent()
        // The backup: the iPhone's library and its sync files as they are now.
        let restored = sandbox.appendingPathComponent("iPhone restored", isDirectory: true)
        try FileManager.default.copyItem(at: world.phone.dataDirectory, to: restored)

        let described = "{\"pictures\":2,\"described\":\"a harbour at dusk\"}"
        try write(described, as: Name.descriptions, in: world.macPackage)
        await sync(world.mac)
        XCTAssertEqual(manifests(world).count, 2)

        // Put back on another install: the same folder and store, and an install's ID of its own.
        let preferences = makeSandboxedPreferences("sync-content-restored")
        SyncPreferences.bookmark.write(SyncPreferences.bookmark.read(from: world.phone.preferences), to: preferences)
        SyncPreferences.storeID.write(SyncPreferences.storeID.read(from: world.phone.preferences), to: preferences)
        let device = try makeDevice(
            "iPhone restored", in: sandbox, drive: drive, preferences: preferences, dataDirectory: restored,
            library: world.phone.host.library
        )
        await sync(device)
        let row = try XCTUnwrap(device.host.library.books.first { $0.id == world.bookID })
        let package = device.host.syncPackage(of: row).url
        XCTAssertEqual(text(of: Name.descriptions, in: package), described, "the restored library takes the Mac's change")
        XCTAssertEqual(device.host.updates.map(\.keptLocalChanges), [false], "an old file is no change of the restored library's")

        await sync(world.mac)
        XCTAssertEqual(text(of: Name.descriptions, in: world.macPackage), described, "the restored library's old descriptions never went up")
        XCTAssertEqual(manifests(world).count, 2, "no version of the book was made from the backup")
    }

    // MARK: - A text replaced by its recording (B250)

    /// A bookmark at the letter `offset` of a text, whose words it holds, or, as a recording's holds none, at a time.
    private func bookmark(_ number: Int, at offset: Int, inText: Bool = true) -> Bookmark {
        Bookmark(
            id: Fixtures.id(number), number: number, chapterIndex: 0, characterOffset: offset, label: "Mark \(number)",
            dateCreated: Date(timeIntervalSince1970: 1_699_000_000 + TimeInterval(number)),
            anchor: inText ? TextAnchor(before: "the ferry", after: "at \(offset)", fraction: 0.5) : nil
        )
    }

    /// A reading position in the same way, left `minute` minutes after the first.
    private func position(at offset: Int, inText: Bool = true, minute: TimeInterval) -> ReadingPosition {
        var place = ReadingPosition(chapterIndex: 0, characterOffset: offset, anchor: bookmark(0, at: offset, inText: inText).anchor)
        place.lastUpdated = Date(timeIntervalSince1970: 1_699_000_000 + minute * 60)
        return place
    }

    /// Puts a recording in the place of the book's text on `device`, as Replace Existing does (FU83): its places are times
    /// then, and its text's voice and speed go.
    private func replaceByRecording(_ device: Device, _ world: World, in package: URL) throws {
        try write("The book, read aloud.", as: "Harbour.m4b", in: package)
        try deleteInTextMouth([Name.book], replacedBy: "Harbour.m4b", in: package)
        device.host.library.edit(world.bookID) { row in
            row.format = .audio
            row.md5Hash = "harbour-read-aloud"
            row.filePath = package.appendingPathComponent("Harbour.m4b").path
            row.localWPM = nil
            row.bookmarks = row.bookmarks.map { bookmark($0.number, at: $0.characterOffset * 10, inText: false) }
            row.readingPosition = row.readingPosition.map { saved in
                var moved = position(at: saved.characterOffset * 10, inText: false, minute: 0)
                moved.lastUpdated = saved.lastUpdated.addingTimeInterval(0.001)
                return moved
            }
        }
    }

    /// Puts `text`, as the file `name`, in the place of `old`, the book's file on `device`, as Replace Existing does. The
    /// row's places stay as they are.
    private func replaceByText(_ device: Device, _ world: World, in package: URL, old: String, name: String, text: String) throws {
        try write(text, as: name, in: package)
        try deleteInTextMouth([old], replacedBy: name, in: package)
        device.host.library.edit(world.bookID) { row in
            row.format = .txt
            row.md5Hash = "text of \(name)"
            row.filePath = package.appendingPathComponent(name).path
        }
    }

    /// A narrated EPUB takes the place of its text on the Mac. The places, now times, reach the iPhone only with the file,
    /// for the text there would open at a wrong word. What the listener reads and marks on the iPhone meanwhile is found in
    /// the recording by its words, and both devices end with every bookmark, at the later reading.
    func testPlacesWaitForTheRecordingThatTookTheirTextsPlace() async throws {
        let world = try await makeWorld()
        world.mac.host.library.edit(world.bookID) { row in
            row.readingPosition = position(at: 100, minute: 1)
            row.bookmarks = [bookmark(1, at: 40)]
            row.localWPM = 250
        }
        await sync(world.mac)
        await sync(world.phone)
        func row(_ device: Device) throws -> Book { try XCTUnwrap(device.host.library.books.first { $0.id == world.bookID }) }
        func offsets(_ device: Device) throws -> [Int] {
            try [row(device).readingPosition?.characterOffset ?? -1] + row(device).bookmarks.map(\.characterOffset)
        }
        XCTAssertEqual(try offsets(world.phone), [100, 40])

        // The Mac sends its changes, but not yet the file.
        try replaceByRecording(world.mac, world, in: world.macPackage)
        world.mac.center.moment(.background)
        await world.mac.center.waitUntilIdle()
        XCTAssertEqual(world.mac.center.status.booksAwaitingUpload, ["A Book"], "the status says what waits")
        await sync(world.phone)
        XCTAssertEqual(try offsets(world.phone), [100, 40], "no time counts as letters")
        XCTAssertEqual(try row(world.phone).localWPM, 250)

        // The iPhone reads on in the text, marks a place, and names the first bookmark.
        world.phone.host.library.edit(world.bookID) { row in
            row.readingPosition = position(at: 150, minute: 5)
            row.bookmarks[0].label = "The quay"
            row.bookmarks.append(bookmark(2, at: 120))
            row.localWPM = 300
        }
        await sync(world.phone)
        for _ in 0..<2 {
            await sync(world.mac)
            await sync(world.phone)
        }
        for device in [world.mac, world.phone] {
            XCTAssertEqual(try row(device).format, .audio)
            XCTAssertEqual(try offsets(device), [1_500, 400, 1_200])
            XCTAssertEqual(try row(device).bookmarks.map(\.label), ["The quay", "Mark 2"])
            XCTAssertNil(try row(device).localWPM, "words a minute are no speed of a recording")
            XCTAssertEqual(device.center.status.booksAwaitingUpload, [])
        }
        XCTAssertEqual(text(of: "Harbour.m4b", in: world.phonePackage), "The book, read aloud.")
    }

    /// The other device holds the book open for days: its reading goes on in the text, and reaches the recording each time.
    func testReadingOnInTheTextReachesTheRecording() async throws {
        let world = try await makeWorld()
        world.phone.host.busy = [world.bookID]
        try replaceByRecording(world.mac, world, in: world.macPackage)
        await sync(world.mac)
        for minute in 1...3 {
            world.phone.host.library.edit(world.bookID) { $0.readingPosition = position(at: minute * 100, minute: TimeInterval(minute)) }
            await sync(world.phone)
            await sync(world.mac)
            XCTAssertEqual(world.mac.host.library.books.first?.readingPosition?.characterOffset, minute * 1_000)
            XCTAssertEqual(world.phone.host.library.books.first?.readingPosition?.characterOffset, minute * 100)
        }
        world.phone.host.busy = []
        await sync(world.phone)
        XCTAssertEqual(world.phone.host.library.books.first?.format, .audio)
        XCTAssertEqual(world.phone.host.library.books.first?.readingPosition?.characterOffset, 3_000)
        // Neither answers the other's places for ever.
        let settled = [world.mac.host.library, world.phone.host.library]
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual([world.mac.host.library, world.phone.host.library], settled)
        XCTAssertEqual(world.mac.center.status.pendingChanges, 0)
    }

    /// A recording replaced by a text that says other words lets its places go. The iPhone keeps its own until that text is
    /// there, and none of its times then counts as letters.
    func testATextInPlaceOfARecordingTakesNoTimes() async throws {
        let world = try await makeWorld()
        try replaceByRecording(world.mac, world, in: world.macPackage)
        world.mac.host.library.edit(world.bookID) { row in
            row.readingPosition = position(at: 9_000, inText: false, minute: 1)
            row.bookmarks = [bookmark(1, at: 4_000, inText: false)]
            row.localWPM = 1.5
        }
        for device in [world.mac, world.phone, world.mac, world.phone] { await sync(device) }
        XCTAssertEqual(world.phone.host.library.books.first?.readingPosition?.characterOffset, 9_000)
        XCTAssertEqual(world.phone.host.library.books.first?.localWPM, 1.5)

        try replaceByText(world.mac, world, in: world.macPackage, old: "Harbour.m4b", name: "Other.txt", text: "Another text.")
        world.mac.host.library.edit(world.bookID) { row in
            row.readingPosition = nil
            row.bookmarks = []
            row.localWPM = nil
        }
        world.mac.center.moment(.background)
        await world.mac.center.waitUntilIdle()
        await sync(world.phone)
        XCTAssertEqual(world.phone.host.library.books.first?.bookmarks.count, 1, "kept until the text is there")
        world.phone.host.library.edit(world.bookID) { $0.readingPosition = position(at: 9_500, inText: false, minute: 5) }
        for device in [world.phone, world.mac, world.phone, world.mac, world.phone] { await sync(device) }
        for device in [world.mac, world.phone] {
            let row = try XCTUnwrap(device.host.library.books.first)
            XCTAssertEqual(row.format, .txt)
            XCTAssertNil(row.readingPosition)
            XCTAssertNil(row.localWPM)
            XCTAssertEqual(row.bookmarks, [])
        }
    }

    /// On the Mac a text takes the recording's place again. Before it goes up, the iPhone's own new text wins. What the
    /// listener has saved in the Mac's text fits that one too: it goes out, and the store's older place never replaces it.
    func testPlacesInATextGoOutOnceAnotherDevicesTextWins() async throws {
        let world = try await makeWorld()
        world.mac.host.library.edit(world.bookID) { $0.readingPosition = position(at: 100, minute: 1) }
        try replaceByRecording(world.mac, world, in: world.macPackage)
        await sync(world.mac)
        try replaceByText(world.mac, world, in: world.macPackage, old: "Harbour.m4b", name: "Other.txt", text: "Another text.")
        world.mac.host.library.edit(world.bookID) { row in
            row.readingPosition = position(at: 300, minute: 5)
            row.bookmarks = [bookmark(1, at: 260)]
        }
        try replaceByText(world.phone, world, in: world.phonePackage, old: Name.book, name: "Third.txt", text: "A third text.")
        for device in [world.phone, world.mac, world.phone, world.mac] { await sync(device) }
        for device in [world.mac, world.phone] {
            let row = try XCTUnwrap(device.host.library.books.first)
            XCTAssertEqual(row.format, .txt)
            XCTAssertEqual(row.readingPosition?.characterOffset, 300)
            XCTAssertEqual(row.bookmarks.map(\.characterOffset), [260])
            XCTAssertEqual(device.center.status.booksAwaitingUpload, [])
        }
    }

    // MARK: - Two books in one package

    /// Gives the Mac's package in `world` another book, which names the same file, as an older import could leave two
    /// (B328). The iPhone downloads it into a package of its own. The Mac's package then has the pointer of that other
    /// book, whose ID this returns, since it went up last.
    private func addSharingBook(to world: World, addedAt seconds: TimeInterval = 1_600_000_050) async throws -> UUID {
        let id = UUID()
        world.mac.host.library.books.append(Book(
            id: id, title: "The Same Files", author: "Test Fixture", format: .txt,
            filePath: world.macPackage.appendingPathComponent(Name.book).path, md5Hash: "sync-content-\(id.uuidString)",
            folderPath: "", dateAdded: Date(timeIntervalSince1970: seconds), tmbDirectoryName: world.macPackage.lastPathComponent
        ))
        await sync(world.mac)
        await sync(world.phone)
        _ = try await download(id, on: world.phone, from: world.folder)
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, id)
        return id
    }

    /// Has the row of the book `id` on the Mac name the package at `package`.
    private func put(_ id: UUID, into package: URL, in world: World) throws {
        let index = try XCTUnwrap(world.mac.host.library.books.firstIndex { $0.id == id })
        world.mac.host.library.books[index].tmbDirectoryName = package.lastPathComponent
        world.mac.host.library.books[index].filePath = package.appendingPathComponent(Name.book).path
    }

    /// The book that the package's pointer names leaves the Mac's library alone, and the text of the one that stays is
    /// changed. That change has to reach the iPhone, and the Mac has to get the next one that is made there (B328). The
    /// sync folder keeps every file, and the removed book is back, In Cloud, in a package of its own.
    func testTheBookThatStaysInASharedPackageGoesOnSyncing() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        let stored = try FileManager.default.subpathsOfDirectory(atPath: world.folder.appendingPathComponent("Books").path)
        world.mac.host.library.removeBook(id: other)
        try write("The book, corrected on the Mac.", as: Name.book, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, corrected on the Mac.")

        try write("The book, corrected again on the iPhone.", as: Name.book, in: world.phonePackage)
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), "The book, corrected again on the iPhone.")

        let left = try FileManager.default.subpathsOfDirectory(atPath: world.folder.appendingPathComponent("Books").path)
        XCTAssertTrue(Set(left).isSuperset(of: stored))
        let back = try package(of: other, on: world.mac)
        XCTAssertNotEqual(back.lastPathComponent, world.macPackage.lastPathComponent)
        XCTAssertTrue(StoreFetch.isMissingFiles(back))
        XCTAssertEqual(try text(of: Name.book, in: package(of: other, on: world.phone)), "The book, as it was first imported.")
    }

    /// While both books are in the library, the package stays with the one that its pointer names, and a change goes up as
    /// that one's alone. Once that one has left, the other sends it too.
    func testASharedPackageStaysWithTheBookThatItsPointerNames() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world), edition = "The book, corrected while both use it."
        try write(edition, as: Name.book, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, other)
        XCTAssertEqual(try text(of: Name.book, in: package(of: other, on: world.phone)), edition)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, as it was first imported.")

        world.mac.host.library.removeBook(id: other)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, world.bookID)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), edition)
    }

    /// Of several books that stay, the one added first takes the package over, wherever its row is, unless its files stay
    /// out of the sync folder, since each device fetches them from the web.
    func testTheBookAddedFirstTakesThePackageOver() async throws {
        for isFromTheWeb in [false, true] {
            let world = try await makeWorld()
            let first = try await addSharingBook(to: world, addedAt: 1_500_000_000), named = try await addSharingBook(to: world)
            if isFromTheWeb {
                var source = WebSource(address: WebTestPages.address)
                source.reloadHours = 24
                let index = try XCTUnwrap(world.mac.host.library.books.firstIndex { $0.id == first })
                world.mac.host.library.books[index].webSource = source
            }
            world.mac.host.library.removeBook(id: named)
            await sync(world.mac)
            XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, isFromTheWeb ? world.bookID : first)
        }
    }

    /// The iPhone removes the book that the pointer names from all devices while the Mac is off, with a change there that
    /// hasn't gone up. The Mac's next sync takes the removal, and the change goes up as the other book's.
    func testAnotherDeviceRemovesTheBookThatThePointerNames() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        try write("The book, corrected on the Mac.", as: Name.book, in: world.macPackage)
        try world.phone.center.removing(other, from: world.phone.host) { world.phone.host.library.removeBook(id: other) }
        world.phone.center.libraryDidChange()
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, world.bookID)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, corrected on the Mac.")
        for device in [world.mac, world.phone] { XCTAssertEqual(device.host.library.books.map(\.id), [world.bookID]) }
    }

    /// A shared package often has the name of the book that was removed. That book comes back with the next merge: once
    /// another device has something new, such as a place read to in it, or as TextMouth is launched again. Its placeholder
    /// would have the same name, and take the record and the pointer from the book that stays. It gets a package beside it.
    func testARemovedBookComesBackBesideThePackageNamedAfterIt() async throws {
        for isLaunchedAgain in [false, true] {
            let world = try await makeWorld()
            let other = try await addSharingBook(to: world), row = try XCTUnwrap(world.mac.host.bookByID(other))
            let name = TextMouthPaths.tmbName(title: row.title, author: row.author, dateAdded: row.dateAdded, bookID: other)
            let shared = world.macPackage.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
            try FileManager.default.moveItem(at: world.macPackage, to: shared)
            for id in [world.bookID, other] { try put(id, into: shared, in: world) }
            // As the removal leaves it: the record names the book that stays.
            try XCTUnwrap(world.mac.host.bookByID(world.bookID)).saveBookInfoThrowing(inPackageAt: shared)
            world.mac.host.library.removeBook(id: other)

            let mac = try isLaunchedAgain ? restartMac(of: world).mac : world.mac
            if !isLaunchedAgain {
                // Here the pointer names that book, too, before the merge. A launch merges first.
                await sync(mac)
                world.phone.host.library.edit(other) { $0.readingPosition = position(at: 10, minute: 1) }
                await sync(world.phone)
            }
            await sync(mac)

            let back = try package(of: other, on: mac)
            XCTAssertNotEqual(back.lastPathComponent, name)
            XCTAssertTrue(StoreFetch.isMissingFiles(back))
            XCTAssertEqual(StoreFetch.pointer(in: shared)?.bookID, world.bookID)
            XCTAssertFalse(StoreFetch.isMissingFiles(shared))
            XCTAssertEqual(try BookInfo.load(from: shared).metadata.bookID, world.bookID)
        }
    }

    /// The launch separates two books that share a package by copying it with its pointer, which names one of them. The
    /// copy of the other is that book's from the next sync on, though the named one is in the library still.
    func testEachOfTwoSeparatedPackagesSyncsAsItsOwnBook() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        let copy = world.macPackage.deletingLastPathComponent().appendingPathComponent("A Copy.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: world.macPackage, to: copy)
        try put(world.bookID, into: copy, in: world)
        try write("The book, corrected on the Mac.", as: Name.book, in: copy)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(StoreFetch.pointer(in: copy)?.bookID, world.bookID)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, other)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, corrected on the Mac.")
        XCTAssertEqual(try text(of: Name.book, in: package(of: other, on: world.phone)), "The book, as it was first imported.")
    }

    /// Replace Existing of one of two books that share a package. The new copy goes up as that book's next version, and the
    /// iPhone takes it. The other book goes on in the old package, and its file stays on both devices (FU80).
    func testACopyThatReplacesOneOfTwoBooksInAPackageReachesTheOtherDevice() async throws {
        let world = try await makeWorld(), edition = "Another Edition.txt", old = "The book, as it was first imported."
        let other = try await addSharingBook(to: world)
        let new = try makeReplacement(of: world.bookID, by: edition, on: world.mac)
        try commitReplacement(of: world.bookID, by: edition, at: new, on: world.mac, removingOld: false)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(StoreFetch.pointer(in: new)?.bookID, world.bookID)
        XCTAssertFalse(StoreFetch.isMissingFiles(new))
        XCTAssertNil(text(of: Name.book, in: new), "the replaced file came back")
        XCTAssertEqual(text(of: edition, in: world.phonePackage), "Another edition.")
        XCTAssertNil(text(of: Name.book, in: world.phonePackage))
        XCTAssertEqual(try keptFiles(in: world.phonePackage), [], "it was replaced on purpose")
        XCTAssertEqual(world.phone.host.bookByID(world.bookID)?.bookFileURL.lastPathComponent, edition)

        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, other)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), old)
        XCTAssertEqual(try text(of: Name.book, in: package(of: other, on: world.phone)), old)
    }

    /// A power cut left the pointer of the Mac's package empty. The book stopped syncing for good, and nothing said so
    /// (FU80). The next sync writes the pointer anew, whether or not the book changed meanwhile on either device, and
    /// whether the iPhone's version comes before that or after. Both devices then hold the same file, and keep the other.
    func testABookWithADamagedPointerGoesOnSyncing() async throws {
        let ours = "The book, corrected on the Mac.", theirs = "The book, corrected on the iPhone."
        for (isChangedHere, isChangedThere) in [(false, false), (true, false), (false, true), (true, true)] {
            let world = try await makeWorld(), first = "The book, as it was first imported."
            try write("", as: StorePointer.fileName, in: world.macPackage)
            if isChangedHere { try write(ours, as: Name.book, in: world.macPackage) }
            if isChangedThere { try write(theirs, as: Name.book, in: world.phonePackage) }
            if isChangedThere { await sync(world.phone) }
            for _ in 0..<2 {
                await sync(world.mac)
                await sync(world.phone)
            }
            XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, world.bookID, "the pointer is still damaged")
            for package in [world.macPackage, world.phonePackage] {
                XCTAssertEqual(text(of: Name.book, in: package), isChangedHere ? ours : isChangedThere ? theirs : first)
            }
            // Nothing says what the Mac's file was made from, so the iPhone keeps its own beside it.
            XCTAssertEqual(try keptFiles(in: world.macPackage), isChangedHere && isChangedThere ? [theirs] : [])
            XCTAssertEqual(try keptFiles(in: world.phonePackage), isChangedHere ? [isChangedThere ? theirs : first] : [])
            XCTAssertEqual(manifests(world).count, 1 + (isChangedHere ? 1 : 0) + (isChangedThere ? 1 : 0))

            // And it goes on from there, in both directions.
            try write("The book, corrected once more.", as: Name.book, in: world.phonePackage)
            await sync(world.phone)
            await sync(world.mac)
            XCTAssertEqual(text(of: Name.book, in: world.macPackage), "The book, corrected once more.")
        }
    }

    /// Of two books that share the package, the one that would take it over gets the pointer that is written anew. The other
    /// waits, as for any pointer that names its neighbour (B328).
    func testADamagedPointerOfASharedPackageGoesToOneOfItsBooks() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        try write("{", as: StorePointer.fileName, in: world.macPackage)
        await sync(world.mac)
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, world.bookID)
        await sync(world.phone)
        for id in [world.bookID, other] {
            XCTAssertEqual(try text(of: Name.book, in: package(of: id, on: world.phone)), "The book, as it was first imported.")
        }
        XCTAssertEqual(world.mac.host.library.books.count, 2)
    }

    /// The list of the other book's files has yet to arrive when the package is that book's to have. Until it does, nothing
    /// changes and nothing goes up. A library that TextMouth 0.6.13 left so goes on in the same way.
    func testAPackageWaitsForTheListOfItsNextBooksFiles() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        world.mac.host.library.removeBook(id: other)
        try write("The book, corrected on the Mac.", as: Name.book, in: world.macPackage)
        let (mac, folder) = try restartMac(of: world), list = try XCTUnwrap(manifests(world).first)
        for isAway in [true, false] {
            folder.setNotDownloaded(list, isAway)
            await sync(mac)
            XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, isAway ? other : world.bookID)
            XCTAssertEqual(manifests(world).count, isAway ? 1 : 2)
        }
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, corrected on the Mac.")
    }

    /// The iPhone changed the book that stays, before the Mac's package was that book's. The Mac takes the iPhone's
    /// version. Where the Mac had changed the file too, one of the two is in use on both devices, and the other is kept.
    func testAPackageTakesTheNewerVersionOfItsNextBook() async throws {
        let ours = "The book, corrected on the Mac.", theirs = "The book, corrected on the iPhone."
        for isChangedHere in [false, true] {
            let world = try await makeWorld()
            let other = try await addSharingBook(to: world)
            try write(theirs, as: Name.book, in: world.phonePackage)
            await sync(world.phone)
            if isChangedHere { try write(ours, as: Name.book, in: world.macPackage) }
            world.mac.host.library.removeBook(id: other)
            for _ in 0..<2 {
                await sync(world.mac)
                await sync(world.phone)
            }
            let book = try XCTUnwrap(text(of: Name.book, in: world.macPackage))
            XCTAssertEqual(text(of: Name.book, in: world.phonePackage), book)
            let kept = try [world.macPackage, world.phonePackage].flatMap(keptFiles(in:))
            XCTAssertEqual(Set(kept + [book]), isChangedHere ? [ours, theirs] : [theirs])
        }
    }

    /// The Mac's package had no pointer when the iPhone's version came, as in a library copied from another Mac by hand. The
    /// Mac then counts that version as held, though its file never came. The other book gives the package a pointer and is
    /// removed. The Mac's older file makes room for the iPhone's, and one that was changed there goes up, with the iPhone's
    /// kept beside it.
    func testAPackageThatHadNoPointerSendsNoOlderFile() async throws {
        let ours = "The book, corrected on the Mac.", theirs = "The book, corrected on the iPhone."
        for isChangedHere in [false, true] {
            let world = try await makeWorld()
            try write(theirs, as: Name.book, in: world.phonePackage)
            await sync(world.phone)
            try FileManager.default.removeItem(at: world.macPackage.appendingPathComponent(StorePointer.fileName))
            if isChangedHere { try write(ours, as: Name.book, in: world.macPackage) }
            await sync(world.mac)
            XCTAssertNotEqual(text(of: Name.book, in: world.macPackage), theirs, "a copy that no store tracks stays as it is")

            let other = try await addSharingBook(to: world)
            world.mac.host.library.removeBook(id: other)
            await sync(world.mac)
            await sync(world.phone)
            for package in [world.macPackage, world.phonePackage] {
                XCTAssertEqual(text(of: Name.book, in: package), isChangedHere ? ours : theirs)
                XCTAssertEqual(try keptFiles(in: package), isChangedHere ? [theirs] : [])
            }
        }
    }

    /// The iPhone gave the other book another edition, which came into the package that the two share on the Mac. The book
    /// that stays has it there too, so it goes up as that one's. Each device keeps that one's own file beside it, and says so.
    func testAnEditionOfTheRemovedBookIsKeptBesideTheOtherBooksOwn() async throws {
        let world = try await makeWorld(), edition = "Another edition of the other book."
        let other = try await addSharingBook(to: world)
        try write(edition, as: Name.book, in: package(of: other, on: world.phone))
        await sync(world.phone)
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), edition)

        world.mac.host.library.removeBook(id: other)
        await sync(world.mac)
        await sync(world.phone)
        for (device, package) in [(world.mac, world.macPackage), (world.phone, world.phonePackage)] {
            XCTAssertEqual(text(of: Name.book, in: package), edition)
            XCTAssertEqual(try keptFiles(in: package), ["The book, as it was first imported."])
            let told = device.host.updates.filter(\.keptBothFiles)
            XCTAssertEqual(told.map(\.usesOwnFile), [package == world.macPackage])
        }
    }

    /// TextMouth was stopped as an edition of the other book came into the package: its text is in place, and its picture
    /// descriptions were still to come. The listener removes that book before the next sync. The rest of the edition comes
    /// first. Handed over as it was, the package gave the book that stays the new text with the old descriptions, on every
    /// device (B328).
    func testAnEditionCutShortComesWholeBeforeThePackageIsHandedOver() async throws {
        let world = try await makeWorld(), edition = "Another edition of the other book.", pictures = "{\"pictures\":7}"
        let other = try await addSharingBook(to: world), phonePackage = try package(of: other, on: world.phone)
        try write(edition, as: Name.book, in: phonePackage)
        try write(pictures, as: Name.descriptions, in: phonePackage)
        await sync(world.phone)

        // As the stop leaves it: the pointer follows the file that came, and says which one was on its way.
        let coming = try XCTUnwrap(StoreFetch.pointer(in: phonePackage)).files.filter { [Name.book, Name.descriptions].contains($0.path) }
        var stopped = try XCTUnwrap(StoreFetch.pointer(in: world.macPackage))
        try write(edition, as: Name.book, in: world.macPackage)
        stopped.files = try stopped.files.map { file in
            guard file.path == Name.book else { return file }
            var landed = try XCTUnwrap(coming.first { $0.path == Name.book })
            landed.modified = StoreFetch.modified(world.macPackage.appendingPathComponent(Name.book))
            return landed
        }
        stopped.arriving = StorePointer.Arrival(files: coming.filter { $0.path == Name.descriptions })
        try StoreFetch.write(stopped, in: world.macPackage)

        world.mac.host.library.removeBook(id: other)
        for _ in 0..<2 {
            await sync(world.mac)
            await sync(world.phone)
        }
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, world.bookID)
        for package in [world.macPackage, world.phonePackage] {
            XCTAssertEqual(text(of: Name.book, in: package), edition)
            XCTAssertEqual(text(of: Name.descriptions, in: package), pictures)
        }
    }

    /// Another device's version changes the files of the whole package. So it waits while any book of it is in use (B342).
    func testAnUpdateWaitsForEveryBookOfThePackage() async throws {
        let world = try await makeWorld(), edition = "The other book, corrected on the iPhone."
        let other = try await addSharingBook(to: world)
        try write(edition, as: Name.book, in: package(of: other, on: world.phone))
        await sync(world.phone)
        world.mac.host.busy = [world.bookID]
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), "The book, as it was first imported.")

        world.mac.host.busy = []
        await sync(world.mac)
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), edition)
    }

    /// The Mac's package holds a second file, which only the book that its pointer doesn't name opens. The iPhone deletes
    /// it from its copy of the other book. It stays on the Mac. Where the Mac's files are away as that version comes, only
    /// the pointer as it is can bring them all back, so the version waits for the download (B342).
    func testAnUpdateKeepsAFileThatAnotherBookOfThePackageOpens() async throws {
        let name = "retold.txt", own = "The same story, told another way."
        for isAway in [false, true] {
            let world = try await makeWorld()
            try write(own, as: name, in: world.macPackage)
            await sync(world.mac)
            await sync(world.phone)
            let other = try await addSharingBook(to: world)
            world.mac.host.library.edit(world.bookID) { $0.filePath = world.macPackage.appendingPathComponent(name).path }
            if isAway {
                for file in [Name.book, name, Name.descriptions] {
                    try FileManager.default.removeItem(at: world.macPackage.appendingPathComponent(file))
                }
                await sync(world.mac)
            }

            try deleteInTextMouth([name], in: package(of: other, on: world.phone))
            await sync(world.phone)
            await sync(world.mac)
            if isAway { _ = try await download(other, on: world.mac, from: world.folder) }
            for _ in 0..<2 {
                XCTAssertEqual(text(of: name, in: world.macPackage), own, "away before: \(isAway)")
                await sync(world.mac)
                await sync(world.phone)
            }
            XCTAssertEqual(text(of: name, in: world.macPackage), own, "away before: \(isAway)")
            XCTAssertEqual(text(of: Name.book, in: world.macPackage), "The book, as it was first imported.")
        }
    }

    /// Both books open the same file, and the iPhone puts another in the place of the other book's. A new text is for both,
    /// so the old one goes on the Mac too. A recording isn't for a book that is read as text, whose file stays (B342).
    func testTheFileOfBothBooksGoesOnlyWhereBothTakeTheNewOne() async throws {
        for (name, format) in [("retold.txt", BookFormat.txt), ("aloud.m4b", .audio)] {
            let world = try await makeWorld(), edition = "The other book, made anew on the iPhone."
            let other = try await addSharingBook(to: world), phonePackage = try package(of: other, on: world.phone)
            try write(edition, as: name, in: phonePackage)
            try deleteInTextMouth([Name.book], replacedBy: name, in: phonePackage)
            world.phone.host.library.edit(other) { row in
                row.format = format
                row.md5Hash = "made anew"
                row.filePath = phonePackage.appendingPathComponent(name).path
            }
            await sync(world.phone)
            await sync(world.mac)
            await sync(world.mac)
            XCTAssertEqual(text(of: name, in: world.macPackage), edition)
            XCTAssertEqual(text(of: Name.book, in: world.macPackage), format == .audio ? "The book, as it was first imported." : nil)
        }
    }

    /// The files of the Mac's package are away, and the listener downloads the book that its pointer doesn't name. They come
    /// by the pointer, and with them the name of the file that opens the other book. The row of the book that was asked for
    /// keeps the name of its own file: with the other's, it would open that book from then on (B342).
    func testADownloadLeavesTheRowOfABookThatThePointerDoesNotName() async throws {
        let name = "retold.txt", own = "The same story, told another way."
        let world = try await makeWorld()
        try write(own, as: name, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        let other = try await addSharingBook(to: world)
        world.mac.host.library.edit(world.bookID) { $0.filePath = world.macPackage.appendingPathComponent(name).path }
        for file in [Name.book, name, Name.descriptions] {
            try FileManager.default.removeItem(at: world.macPackage.appendingPathComponent(file))
        }
        await sync(world.mac)
        XCTAssertTrue(StoreFetch.isMissingFiles(world.macPackage))

        let asked = try XCTUnwrap(world.mac.host.library.books.first { $0.id == world.bookID })
        try await world.mac.center.fetchBook(world.mac.host.syncPackage(of: asked)) { _ in }
        XCTAssertFalse(StoreFetch.isMissingFiles(world.macPackage))
        XCTAssertEqual(text(of: name, in: world.macPackage), own)
        for (id, file) in [(world.bookID, name), (other, Name.book)] {
            let row = try XCTUnwrap(world.mac.host.library.books.first { $0.id == id })
            XCTAssertEqual(row.filePath, world.macPackage.appendingPathComponent(file).path)
        }
    }

    /// Remove Download for the book that the package's pointer doesn't name. Its files are those of the book that is named,
    /// so that one's copy in the sync folder proves them, and they go. Asked for a copy of its own, the removal was refused
    /// with "Try again in a moment.", however often the listener tried (B342). Nothing is left to remove after it, for
    /// either book, and a download brings the files back.
    func testRemoveDownloadGoesByTheCopyThatThePointerNames() async throws {
        let world = try await makeWorld()
        let other = try await addSharingBook(to: world)
        let (mac, folder) = try restartMac(of: world)
        await sync(mac)
        let asked = try mac.host.syncPackage(of: XCTUnwrap(mac.host.library.books.first { $0.id == world.bookID }))
        let named = try mac.host.syncPackage(of: XCTUnwrap(mac.host.library.books.first { $0.id == other }))
        try await mac.center.removeBookDownload(asked, mayDownload: true)
        XCTAssertNil(text(of: Name.book, in: world.macPackage))
        XCTAssertEqual(StoreFetch.pointer(in: world.macPackage)?.bookID, other)
        XCTAssertTrue(StoreFetch.isMissingFiles(world.macPackage))
        for package in [asked, named] {
            do {
                try await mac.center.removeBookDownload(package, mayDownload: true)
                XCTFail("nothing was left to remove")
            } catch {
                XCTAssertEqual(error as? SyncRemovalRefusal, .nothingToRemove)
            }
        }

        folder.setArrivesWhenRead(true)
        try await mac.center.fetchBook(asked) { _ in }
        XCTAssertEqual(text(of: Name.book, in: world.macPackage), "The book, as it was first imported.")
        XCTAssertFalse(StoreFetch.isMissingFiles(world.macPackage))
    }

    // MARK: - What the merge lists

    /// The winning content of a book this device holds, naming another manifest, is listed as an update
    /// and not applied; the same manifest is none, even stamped again, as an older TextMouth stamps it.
    func testAnotherDevicesVersionOfAHeldBookIsListed() throws {
        let book = Fixtures.book()
        let library = Fixtures.library(books: [book])
        let held = [book.id: Fixtures.content(of: book, manifest: "m1")]
        let key = SyncKey.book(book.id, .content)
        let newer = Fixtures.entry(key, SyncValueCoding.json(Fixtures.content(of: book, manifest: "m2")), wall: 9, device: "b")
        let changed = SyncMerge.apply(Fixtures.registers([newer]), to: library, voices: nil, held: held)
        XCTAssertEqual(changed.contentUpdates, [SyncContentUpdate(bookID: book.id, content: Fixtures.content(of: book, manifest: "m2"))])
        XCTAssertFalse(changed.appliedKeys.contains(key), "applied only once the files are here")

        // An older TextMouth stamps the content it merged again, unchanged: no update.
        let restamped = Fixtures.entry(key, SyncValueCoding.json(Fixtures.content(of: book, manifest: "m1")), wall: 20, device: "old")
        XCTAssertTrue(SyncMerge.apply(Fixtures.registers([restamped]), to: library, voices: nil, held: held).contentUpdates.isEmpty)

        // A device that knows no content of the book (a library restored from a backup) is asked too.
        let unknown = SyncMerge.apply(Fixtures.registers([newer]), to: library, voices: nil)
        XCTAssertEqual(unknown.contentUpdates.map(\.content.manifest), ["m2"])
    }

    /// A book this device lacks is still a new book, never an update; a book with no content entry is neither.
    func testANewBookIsNotAnUpdate() {
        let book = Fixtures.book()
        let application = SyncMerge.apply(Fixtures.registers(Fixtures.presence(of: book, wall: 5)), to: Fixtures.library(), voices: nil)
        XCTAssertEqual(application.booksToAdd.map(\.book.id), [book.id])
        XCTAssertTrue(application.contentUpdates.isEmpty)
        let plain = SyncMerge.apply(
            Fixtures.registers([Fixtures.entry(.book(book.id, .title), .string("T"), wall: 5)]), to: Fixtures.library(books: [book]), voices: nil
        )
        XCTAssertTrue(plain.contentUpdates.isEmpty)
    }

    // MARK: - Which version a device holds

    /// An engine with its files in `sandbox`, whose clock stands at `seconds`.
    private func makeEngine(_ name: String, in sandbox: URL, at seconds: TimeInterval) throws -> SyncEngine {
        try SyncEngine(
            local: SyncLocalFiles(root: sandbox.appendingPathComponent(name, isDirectory: true)),
            identity: SyncDeviceIdentity(name: name, platform: "test", appVersion: "0.6.2", installID: "install-\(name)"),
            now: { Date(timeIntervalSince1970: seconds) }
        )
    }

    /// Another device's content for a book this device holds is merged, and not stamped again as this
    /// device's own: the device still holds its version until the apply says the files are here.
    func testAnotherDevicesContentIsHeldBackUntilItsFilesAreHere() async throws {
        let sandbox = try makeSandboxDirectory("sync-content-engine")
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let mine = try makeEngine("mine", in: sandbox, at: 1_700_000_000)
        let theirs = try makeEngine("theirs", in: sandbox, at: 1_700_000_100)
        let book = Fixtures.book()
        let library = Fixtures.library(books: [book])
        let key = SyncKey.book(book.id, .content)

        try await mine.record(library: library)
        try await mine.recordContent(Fixtures.content(of: book, manifest: "m1"), for: book.id)
        try await theirs.recordContent(Fixtures.content(of: book, manifest: "m2"), for: book.id)
        _ = try await theirs.exchange(in: folder)
        let exchanged = try await mine.exchange(in: folder)
        XCTAssertTrue(exchanged.changedKeys.contains(key))

        // The record before an apply stamps nothing for the content, and the device still holds m1.
        let recorded = try await mine.record(library: library)
        XCTAssertEqual(recorded.recorded, 0)
        let winning = await mine.contents()
        var holding = await mine.heldContents()
        XCTAssertEqual(winning[book.id]?.manifest, "m2")
        XCTAssertEqual(holding[book.id]?.manifest, "m1")
        let stamp = await mine.entry(for: key)?.stamp
        let theirStamp = await theirs.entry(for: key)?.stamp
        XCTAssertNotNil(stamp)
        XCTAssertEqual(stamp, theirStamp, "still the other device's entry, not stamped again here")

        // A version this device made from m1 meanwhile is not recorded over the other device's: it waits.
        let early = try await mine.recordContent(Fixtures.content(of: book, manifest: "m3"), for: book.id, replacing: "m1")
        XCTAssertFalse(early, "another device's version arrived since the backup looked")
        let unchanged = await mine.contents()
        XCTAssertEqual(unchanged[book.id]?.manifest, "m2")

        // The apply lists the update until its key is reported applied.
        let application = await mine.application(for: library, voices: nil)
        XCTAssertEqual(application.contentUpdates.map(\.content.manifest), ["m2"])
        try await mine.didApply(application, keys: application.appliedKeys)
        let again = await mine.application(for: library, voices: nil)
        XCTAssertEqual(again.contentUpdates.count, 1, "not landed yet: offered again")
        try await mine.didApply(again, keys: [key])
        holding = await mine.heldContents()
        XCTAssertEqual(holding[book.id]?.manifest, "m2")
        let settled = await mine.application(for: library, voices: nil)
        XCTAssertTrue(settled.contentUpdates.isEmpty)
        let quiet = try await mine.record(library: library)
        XCTAssertEqual(quiet.recorded, 0)

        // Holding the winning version, this device's next version of the book is recorded.
        let later = try await mine.recordContent(Fixtures.content(of: book, manifest: "m3"), for: book.id, replacing: "m2")
        XCTAssertTrue(later)
        let winningNow = await mine.contents()
        holding = await mine.heldContents()
        XCTAssertEqual(winningNow[book.id]?.manifest, "m3")
        XCTAssertEqual(holding[book.id]?.manifest, "m3")
    }

    /// A library restored from a backup, whose other devices' files have not downloaded yet, finds no content
    /// for its books and copies each as a first copy: a version recorded before, which its packages' pointers
    /// name. Recorded as old as it is, it loses to the version another device recorded, though its clock is
    /// later and either is merged first; a book no other device recorded keeps it.
    func testATrackedFirstCopyIsRecordedAsOldAsItIs() async throws {
        let sandbox = try makeSandboxDirectory("sync-content-joining")
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let other = try makeEngine("other", in: sandbox, at: 1_700_000_000)
        let restored = try makeEngine("restored", in: sandbox, at: 1_700_000_500)
        let book = Fixtures.book()
        try await other.recordContent(Fixtures.content(of: book, manifest: "newer"), for: book.id)
        try await restored.recordContent(Fixtures.content(of: book, manifest: "older"), for: book.id, joining: true)
        _ = try await other.exchange(in: folder)
        _ = try await restored.exchange(in: folder)
        _ = try await other.exchange(in: folder)
        let restoredSees = await restored.contents()
        let otherSees = await other.contents()
        XCTAssertEqual(restoredSees[book.id]?.manifest, "newer", "the restored library takes the version recorded since its backup")
        XCTAssertEqual(otherSees[book.id]?.manifest, "newer", "the other device keeps its version")

        // A book no other device recorded keeps the restored library's copy.
        let alone = Fixtures.book()
        try await restored.recordContent(Fixtures.content(of: alone, manifest: "only"), for: alone.id, joining: true)
        _ = try await restored.exchange(in: folder)
        _ = try await other.exchange(in: folder)
        let otherSeesAlone = await other.contents()
        XCTAssertEqual(otherSeesAlone[alone.id]?.manifest, "only")
    }
}
