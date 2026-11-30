import XCTest
@testable import TextMouth

/// A library host whose packages are in a folder of the test's own: it makes a
/// placeholder for each book another device added, as `LibraryViewModel` does,
/// with a library folder of its own.
@MainActor private final class PackageHost: SyncLibraryHost {
    var library = Library()
    var maySyncNow = true
    /// Where this device's packages are.
    let libraryDirectory: URL
    /// The center, for the store a placeholder's pointer names.
    weak var center: SyncCenter?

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
        return application.appliedKeys
    }

    func syncDidApply(keptBookIDs: Set<UUID>, mayDownload: Bool) {}

    func syncPackage(of book: Book) -> BookPackage {
        BookPackage(
            bookID: book.id, url: SyncPlaceholder.packageDirectory(of: book, in: libraryDirectory),
            isPackage: true, isAudio: book.format.isAudio
        )
    }
}

/// A book's changed files reach the other devices (B37). Two `SyncCenter`s, each
/// with a library of its own, sync through one folder; all of it is in the test's
/// sandbox, and the folder's place in iCloud Drive is a test's answer. Before B37
/// a book was uploaded once and never again, and a device that held it never
/// looked at its content: the first test here failed.
///
@MainActor
final class SyncChangedContentTests: XCTestCase {
    // MARK: - Two devices

    /// One device: its center, its host, and where its packages are.
    private struct Device {
        var center: SyncCenter
        var host: PackageHost
        var dataDirectory: URL
    }

    /// The names of the files a package of these tests holds.
    private enum Name {
        static let book = "book.txt"
        static let record = "bookInfo.json"
        static let text = "content.md"
        static let descriptions = "descriptions.json"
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
    private func makeDevice(_ name: String, in sandbox: URL, drive: URL) throws -> Device {
        let dataDirectory = sandbox.appendingPathComponent(name, isDirectory: true)
        let libraryDirectory = dataDirectory.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        let drivePath = drive.standardizedFileURL.path
        let environment = SyncCenterEnvironment(
            preferences: makeSandboxedPreferences("sync-content-\(name)"),
            deviceName: name, platform: "macos", appVersion: "0.6.2", isPhone: false,
            makeAccess: { PlainSyncFolderAccess(bookmark: $0) },
            locate: { $0.standardizedFileURL.path.hasPrefix(drivePath) ? .cloud(.iCloudDrive) : .local },
            makeBookmark: { DataDirectoryPreferences.makeBookmark(of: $0) },
            // A path nothing costs on, told at once: an update's fetch may start.
            reachability: NetworkReachability(isOnline: { true }, observe: { $0(NetworkPathReport(isSatisfied: true)) }),
            now: { Date(timeIntervalSince1970: 1_700_000_000) },
            sleep: { _ in try await Task.sleep(for: .seconds(3600)) },
            announce: { _ in },
            freeSpace: { _ in 100_000_000_000 },
            pauseWhileJoining: { _ in }
        )
        let center = SyncCenter(environment: environment)
        let host = PackageHost(libraryDirectory: libraryDirectory)
        host.center = center
        center.install(host: host, dataDirectory: dataDirectory)
        return Device(center: center, host: host, dataDirectory: dataDirectory)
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

    /// The Mac imports a book and sets sync up; the iPhone joins, gets the book as a placeholder, and
    /// fetches it. Both then hold it whole, and nothing waits.
    private func makeWorld() async throws -> World {
        let sandbox = try makeSandboxDirectory("sync-content")
        let drive = sandbox.appendingPathComponent("iCloud Drive", isDirectory: true)
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        let mac = try makeDevice("Mac", in: sandbox, drive: drive)
        let phone = try makeDevice("iPhone", in: sandbox, drive: drive)

        // The Mac's book: its file, its record, its text, and its picture descriptions.
        let bookID = UUID()
        let macPackage = mac.host.libraryDirectory.appendingPathComponent("A Book.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: macPackage, withIntermediateDirectories: true)
        try write("The book, as it was first imported.", as: Name.book, in: macPackage)
        try write("{\"title\":\"A Book\"}", as: Name.record, in: macPackage)
        try write("The Mac's reading of the book.", as: Name.text, in: macPackage)
        try write("{\"pictures\":1}", as: Name.descriptions, in: macPackage)
        mac.host.library.books = [Book(
            id: bookID, title: "A Book", author: "Test Fixture", format: .txt,
            filePath: macPackage.appendingPathComponent(Name.book).path, md5Hash: "sync-content-\(bookID.uuidString)",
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

        // The iPhone has the book as a placeholder, and fetches it.
        let row = try XCTUnwrap(phone.host.library.books.first { $0.id == bookID }, "the book reached the iPhone")
        let phonePackage = phone.host.syncPackage(of: row).url
        XCTAssertTrue(StoreFetch.isMissingFiles(phonePackage))
        let storeID = try XCTUnwrap(phone.center.storeID)
        let bookmark = try XCTUnwrap(DataDirectoryPreferences.makeBookmark(of: folder))
        let fetch = StoreFetch(
            folder: SyncFolder(root: folder, access: PlainSyncFolderAccess(bookmark: bookmark)), storeID: storeID,
            staging: sandbox.appendingPathComponent("FetchStaging", isDirectory: true)
        )
        try await fetch.fetch(package: phonePackage)
        XCTAssertEqual(text(of: Name.descriptions, in: phonePackage), "{\"pictures\":1}")
        // The iPhone reads its own text from the book, as each device does.
        try write("The iPhone's own, longer reading of the same book.", as: Name.text, in: phonePackage)
        await sync(phone)
        await sync(mac)
        let world = World(mac: mac, phone: phone, folder: folder, bookID: bookID, macPackage: macPackage, phonePackage: phonePackage)
        XCTAssertEqual(manifests(world).count, 1, "one version so far")
        return world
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

        // Never a loop: both devices sync again and again, and nothing is uploaded or fetched.
        for _ in 0..<2 {
            await sync(world.mac)
            await sync(world.phone)
        }
        XCTAssertEqual(manifests(world).count, 2)
    }

    /// The book's own file, replaced on the Mac (a reload, an edit of its audio), reaches the iPhone, and
    /// the host is told, so the row follows and the text is read again.
    func testAChangedBookFileReachesTheOtherDevice() async throws {
        let world = try await makeWorld()
        try write("The book, reloaded from its address with a new chapter.", as: Name.book, in: world.macPackage)
        await sync(world.mac)
        await sync(world.phone)
        XCTAssertEqual(text(of: Name.book, in: world.phonePackage), "The book, reloaded from its address with a new chapter.")
        XCTAssertEqual(text(of: Name.text, in: world.phonePackage), "The iPhone's own, longer reading of the same book.", "the old text stays, to move the places from")
    }
}
