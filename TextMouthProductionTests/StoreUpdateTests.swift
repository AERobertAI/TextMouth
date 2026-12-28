import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A book's changed files in the store (B37): what counts as a change to upload
/// (`StoreBackup.look(at:)`, `StoreBackup.back(up:)`), and how a device that
/// holds the book takes another device's version (`StoreFetch.update`). Every folder
/// is in the test's sandbox, and the drive is `SyncTestDrive`.
final class StoreUpdateTests: XCTestCase {
    /// A made-up book.
    private let bookID = UUID(uuidString: "66666666-6666-6666-6666-666666666666") ?? UUID()

    /// Two devices that hold one book: `first` backed it up, and `second` fetched it whole.
    private struct World {
        var drive: SyncTestDrive
        var storeID: UUID
        /// The first device's backup and package.
        var backup: StoreBackup
        var first: URL
        /// The second device's fetch, backup, and package.
        var fetch: StoreFetch
        var secondBackup: StoreBackup
        var second: URL
        /// The manifest both hold.
        var manifest: String
    }

    /// The names of the files a package of these tests holds.
    private enum Name {
        static let book = "book.txt"
        static let record = "bookInfo.json"
        static let text = "content.md"
        static let index = "contentIndex.json"
        static let descriptions = "descriptions.json"
        static let transcript = "transcript.json"
    }

    /// Writes `text` as the file `name` of `package`.
    private func write(_ text: String, as name: String, in package: URL) throws {
        try Data(text.utf8).write(to: package.appendingPathComponent(name))
    }

    /// The text of the file `name` of `package`, or nil when it is not there.
    private func text(of name: String, in package: URL) -> String? {
        try? String(contentsOf: package.appendingPathComponent(name), encoding: .utf8)
    }

    /// Backs a book up from the first device and fetches it whole onto the second, which then
    /// reads its own text from it, as each device does. The book's own file is called `source`.
    private func makeWorld(source: String = Name.book) async throws -> World {
        let sandbox = try makeSandboxDirectory("store-update")
        let first = sandbox.appendingPathComponent("First.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try write("The book, as it was first imported.", as: source, in: first)
        try write("{\"title\":\"First\"}", as: Name.record, in: first)
        try write("The first device's reading of the book.", as: Name.text, in: first)
        try write("{\"index\":1}", as: Name.index, in: first)
        try write("{\"pictures\":1}", as: Name.descriptions, in: first)
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("StagingFirst"))
        let result = try backup.back(up: first, bookID: bookID, source: source)

        let second = sandbox.appendingPathComponent("Second.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try write("{\"title\":\"Second\"}", as: Name.record, in: second)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: storeID, manifestName: result.manifestName, manifest: result.manifest), in: second)
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("StagingSecond"))
        try await fetch.fetch(package: second)
        // The second device's own reading: other bytes than the first's, of another length.
        try write("The second device's own, longer reading of the same book.", as: Name.text, in: second)
        let secondBackup = StoreBackup(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("StagingSecondUp"))
        return World(
            drive: drive, storeID: storeID, backup: backup, first: first, fetch: fetch,
            secondBackup: secondBackup, second: second, manifest: result.manifestName
        )
    }

    /// What the backup's scan finds of `package`, for a device that holds `held` while the registers name `recorded`,
    /// and whose row names `source`.
    private func look(_ package: URL, _ world: World, recorded: String? = nil, held: String? = nil, source: String? = nil) -> StoreBackupLook {
        StoreBackup.look(
            at: package, bookID: bookID, storeID: world.storeID, recorded: recorded ?? world.manifest, held: held ?? world.manifest, source: source
        )
    }

    /// Whether `package` has a change to upload, for a device that holds `held` while the registers name `recorded`.
    private func hasChange(_ package: URL, _ world: World, recorded: String? = nil, held: String? = nil) -> Bool {
        look(package, world, recorded: recorded, held: held) == .changed
    }

    /// The manifests the store holds of the book.
    private func manifests(_ world: World) throws -> [String] {
        try world.drive.list(world.backup.folder.bookFolder(bookID)).map(\.name).filter { $0.hasSuffix(".manifest.json") }
    }

    // MARK: - What is a change to upload

    /// A record or a text cache that changed alone is no change: nothing is copied, and the manifest stands.
    /// This is what keeps two devices, each reading its own text, from uploading to each other for ever.
    func testARecordOrTextCacheChangeIsNoChangeToUpload() async throws {
        let world = try await makeWorld()
        XCTAssertFalse(hasChange(world.first, world), "a book just backed up")
        try write("{\"title\":\"First\",\"place\":12345}", as: Name.record, in: world.first)
        try write("Redo Text Extraction wrote this text again, at another length.", as: Name.text, in: world.first)
        try write("{\"index\":2,\"more\":true}", as: Name.index, in: world.first)
        XCTAssertFalse(hasChange(world.first, world))
        let copied = world.drive.copiedNames.count
        let again = try world.backup.back(up: world.first, bookID: bookID)
        XCTAssertEqual(again.manifestName, world.manifest)
        XCTAssertEqual(again.bytesCopied, 0)
        XCTAssertEqual(world.drive.copiedNames.count, copied, "not even the record's blob goes up")
        XCTAssertEqual(try manifests(world), [world.manifest])
    }

    /// Picture descriptions written again are a change, and only their blob goes up with the new manifest.
    func testChangedDescriptionsAreAChangeAndOnlyTheirBlobGoesUp() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.first)
        XCTAssertTrue(hasChange(world.first, world))
        let copied = world.drive.copiedNames.count
        let next = try world.backup.back(up: world.first, bookID: bookID)
        XCTAssertNotEqual(next.manifestName, world.manifest)
        let digest = try FileDigest.sha256(of: world.first.appendingPathComponent(Name.descriptions))
        XCTAssertEqual(Array(world.drive.copiedNames.dropFirst(copied)), [digest + ".json"], "the changed file alone")
        XCTAssertEqual(Set(try manifests(world)), [world.manifest, next.manifestName], "the old manifest stays (R4)")
        // Until the copy is recorded the pointer names the version the device holds; once it is, the book is quiet.
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, world.manifest, "the copy is not recorded yet")
        try world.backup.markUploaded(package: world.first, bookID: bookID, result: next)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, next.manifestName)
        XCTAssertFalse(hasChange(world.first, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// An edit made while a copy uploads, even one that keeps the file's size, is found once the copy is
    /// recorded: the pointer takes each file's time from before it was copied, not from when the upload ended.
    func testAnEditWhileTheCopyUploadsIsFoundAgain() async throws {
        let world = try await makeWorld()
        let descriptions = world.first.appendingPathComponent(Name.descriptions)
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.first)
        let next = try world.backup.back(up: world.first, bookID: bookID)
        // The listener corrects one word while the copy uploads: the same number of bytes, a later time.
        try write("{\"pictures\":2,\"described\":\"a harbour at dawn\"}", as: Name.descriptions, in: world.first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 120)], ofItemAtPath: descriptions.path)
        try world.backup.markUploaded(package: world.first, bookID: bookID, result: next)
        XCTAssertTrue(
            hasChange(world.first, world, recorded: next.manifestName, held: next.manifestName),
            "the correction made during the upload must go up as the next version, not pass for the copy recorded"
        )
        let after = try world.backup.back(up: world.first, bookID: bookID)
        XCTAssertNotEqual(after.manifestName, next.manifestName)
        XCTAssertEqual(after.manifest.files.first { $0.path == Name.descriptions }?.sha256, try FileDigest.sha256(of: descriptions))
    }

    /// A file added, removed, or replaced is a change; a file only touched is found unchanged once it is read.
    func testAddedRemovedAndTouchedFiles() async throws {
        let world = try await makeWorld()
        try write("{\"segments\":[]}", as: Name.transcript, in: world.first)
        XCTAssertTrue(hasChange(world.first, world), "a transcript was added")
        try FileManager.default.removeItem(at: world.first.appendingPathComponent(Name.transcript))
        XCTAssertFalse(hasChange(world.first, world))
        try FileManager.default.removeItem(at: world.first.appendingPathComponent(Name.descriptions))
        XCTAssertFalse(hasChange(world.first, world), "the descriptions went missing, and are away")
        StoreFetch.noteDeleted([Name.descriptions], in: world.first)
        XCTAssertTrue(hasChange(world.first, world), "TextMouth deleted the descriptions")
        try write("{\"pictures\":1}", as: Name.descriptions, in: world.first)
        // The same bytes at another time: looked at, read once, and found to be the same book.
        let later = Date(timeIntervalSinceNow: 120)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: world.first.appendingPathComponent(Name.descriptions).path)
        XCTAssertTrue(hasChange(world.first, world), "by its time the file looks changed")
        XCTAssertEqual(try world.backup.back(up: world.first, bookID: bookID).manifestName, world.manifest)
        XCTAssertFalse(hasChange(world.first, world), "the pointer took the file's time, so it is not read again")
    }

    /// Nothing is uploaded from a book another device's version waits for, from one this store does not
    /// track, or from one with a file away.
    func testBooksThatAreNotThisDevicesToUpload() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":3,\"described\":\"a lighthouse\"}", as: Name.descriptions, in: world.second)
        XCTAssertTrue(hasChange(world.second, world))
        XCTAssertEqual(look(world.second, world, recorded: "another.manifest.json"), .unchanged, "another device's version comes first")
        XCTAssertEqual(
            StoreBackup.look(at: world.second, bookID: bookID, storeID: world.storeID, recorded: world.manifest, held: nil), .unchanged,
            "a device that knows no content of the book"
        )
        XCTAssertEqual(StoreBackup.look(at: world.second, bookID: bookID, storeID: UUID(), recorded: world.manifest, held: world.manifest), .unchanged, "another store's pointer")
        XCTAssertEqual(
            StoreBackup.look(at: world.second, bookID: UUID(), storeID: world.storeID, recorded: world.manifest, held: world.manifest),
            .namesAnotherBook(bookID), "another book's pointer"
        )
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        pointer.files = pointer.files.map { entry in
            var entry = entry
            if entry.path == Name.book { entry.onThisDevice = false }
            return entry
        }
        try StoreFetch.write(pointer, in: world.second)
        XCTAssertFalse(hasChange(world.second, world), "a file is away")
        try FileManager.default.removeItem(at: world.second.appendingPathComponent(StorePointer.fileName))
        XCTAssertFalse(hasChange(world.second, world), "no pointer")
    }

    /// An older TextMouth merged the first device's next version into its registers and baseline without that
    /// version's files: the second device is known to hold the version recorded, and its pointer names the one
    /// before. Its package is never uploaded, which would put the old version back on every device; it takes the
    /// recorded version, and is then quiet.
    func testAPackageHoldingAnOlderVersionTakesTheRecordedOne() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: $0) }
        XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName), .holdsAnotherVersion)
        // The same with a file of the older version changed here: still nothing to upload until the recorded version is in.
        try write("{\"segments\":[\"spoken on the second device\"]}", as: Name.transcript, in: world.second)
        XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName), .holdsAnotherVersion)
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions])
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}")
        XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName), .changed, "now the transcript goes up")
    }

    /// A copy made and never recorded (a stop between the copy and its record) is found again and named the same:
    /// the pointer still names the version recorded, and the changed file still differs from it.
    func testACopyNeverRecordedIsUploadedAgainUnderItsName() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: world.first)
        let next = try world.backup.back(up: world.first, bookID: bookID)
        // The registers still name the first manifest: the record was lost.
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, world.manifest)
        XCTAssertTrue(hasChange(world.first, world), "the descriptions still differ from the version recorded")
        XCTAssertEqual(try world.backup.back(up: world.first, bookID: bookID).manifestName, next.manifestName)
    }

    // MARK: - Taking another device's version

    /// The first device's next version of the book, after `change` to its package, copied and recorded: its
    /// pointer then names it, as the backup leaves it once the record is made. What `change` deletes, TextMouth deleted.
    private func nextVersion(_ world: World, change: (URL) throws -> Void) throws -> StoreBackupResult {
        try nextVersion(of: bookID, in: world.first, by: world.backup, change: change)
    }

    /// The same of the book `id`, whose package is on the device that `backup` is of.
    private func nextVersion(
        of id: UUID, in package: URL, by backup: StoreBackup, change: (URL) throws -> Void
    ) throws -> StoreBackupResult {
        let listed = StoreFetch.pointer(in: package)?.files.map(\.path) ?? []
        try change(package)
        StoreFetch.noteDeleted(listed, in: package)
        let result = try backup.back(up: package, bookID: id)
        try backup.markUploaded(package: package, bookID: id, result: result)
        return result
    }

    /// Only the changed file is fetched; the second device keeps its own text and record, and then has
    /// nothing to upload: the same book has the same name on both.
    func testAnUpdateFetchesOnlyTheChangedFile() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: $0) }
        let reads = world.drive.readLimits.count
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions])
        XCTAssertFalse(outcome.changedContent)
        XCTAssertFalse(outcome.keptLocalChanges)
        XCTAssertEqual(outcome.contentPath, Name.book)
        XCTAssertEqual(world.drive.readLimits.count - reads, 2, "the manifest and one blob")
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}")
        XCTAssertEqual(text(of: Name.text, in: world.second), "The second device's own, longer reading of the same book.")
        XCTAssertEqual(text(of: Name.record, in: world.second), "{\"title\":\"Second\"}")
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        XCTAssertEqual(pointer.manifest, next.manifestName)
        XCTAssertFalse(StoreFetch.isMissingFiles(world.second))
        // No loop: nothing to upload, and a backup all the same names the manifest it took.
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
        XCTAssertEqual(try world.secondBackup.back(up: world.second, bookID: bookID).manifestName, next.manifestName)
        XCTAssertEqual(Set(try manifests(world)), [world.manifest, next.manifestName])
        // Asked again, it does nothing, and reads nothing: a restored library is asked about every book it holds.
        let readsBefore = world.drive.readLimits.count
        let again = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(again.changedPaths, [])
        XCTAssertEqual(world.drive.readLimits.count, readsBefore, "no manifest is read for a book already at that version")
    }

    /// A new book file comes, a dropped file goes, and a text book keeps its own text to read again from.
    func testAChangedBookFileComesAndADroppedFileGoes() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { package in
            try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: package)
            try self.write("The first device's reading of the reloaded book.", as: Name.text, in: package)
            try FileManager.default.removeItem(at: package.appendingPathComponent(Name.descriptions))
        }
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.book, Name.descriptions])
        XCTAssertTrue(outcome.changedContent)
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, reloaded from its address with a new chapter.")
        XCTAssertNil(text(of: Name.descriptions, in: world.second))
        XCTAssertEqual(text(of: Name.text, in: world.second), "The second device's own, longer reading of the same book.", "the old text, to move the places from")
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// Gives the file or folder at `old` in `package` the name `new`, which differs from it in capitals.
    private func respell(_ old: String, as new: String, in package: URL) throws {
        XCTAssertEqual(rename(package.appendingPathComponent(old).path, package.appendingPathComponent(new).path), 0)
    }

    /// The names of the files and folders in `folder` of `package`, as the volume spells them, but the ones every
    /// package of these tests has.
    private func spelledNames(in package: URL, folder: String = "") throws -> Set<String> {
        let others: Set<String> = [Name.record, Name.text, Name.index, Name.descriptions, StorePointer.fileName]
        return Set(try FileManager.default.contentsOfDirectory(atPath: package.appendingPathComponent(folder).path)).subtracting(others)
    }

    /// A file or a folder of tracks that another book of the package opens stays where the version dropped it, however the
    /// name is capitalized, and goes up again with the next one. In a folder that the version still has tracks in, it says
    /// which they are (B342).
    func testADroppedFileThatAnotherBookOpensStays() async throws {
        let world = try await makeWorld()
        let added = try nextVersion(world) { package in
            for folder in ["theirs", "shared"] {
                try FileManager.default.createDirectory(at: package.appendingPathComponent(folder), withIntermediateDirectories: true)
                for track in 1...2 { try self.write("Track \(track).", as: "\(folder)/0\(track).mp3", in: package) }
            }
        }
        _ = try await world.fetch.update(package: world.second, to: added.manifestName, takesDerivedText: true)
        let next = try nextVersion(world) { package in
            for gone in ["theirs", "shared/02.mp3", Name.descriptions] {
                try FileManager.default.removeItem(at: package.appendingPathComponent(gone))
            }
        }
        let outcome = try await world.fetch.update(
            package: world.second, to: next.manifestName, takesDerivedText: true, openedByOthers: ["Theirs", "shared"]
        )
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions, "shared/02.mp3"])
        XCTAssertEqual(try spelledNames(in: world.second), [Name.book, "shared", "theirs"])
        XCTAssertEqual(try spelledNames(in: world.second, folder: "theirs"), ["01.mp3", "02.mp3"])
        XCTAssertEqual(try spelledNames(in: world.second, folder: "shared"), ["01.mp3"])
        XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// A version whose book file has another name only in its capitals. A Mac's volume has one file for both names, so
    /// taking the old name for a dropped file deleted the book's only copy, and sent that on as a deletion. The file
    /// stays, under the new name on disk too, and nothing is fetched for it or goes up.
    func testANameThatChangesOnlyItsCapitalsKeepsTheFile() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.respell(Name.book, as: "Book.TXT", in: $0) }
        XCTAssertEqual(next.manifest.files.filter(\.isBookFile).map(\.path), ["Book.TXT"])
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.contentPath, "Book.TXT")
        XCTAssertTrue(outcome.changedContent, "the row takes the new name")
        XCTAssertFalse(outcome.keptLocalChanges)
        XCTAssertEqual(text(of: "Book.TXT", in: world.second), "The book, as it was first imported.")
        XCTAssertEqual(try spelledNames(in: world.second), ["Book.TXT"])
        XCTAssertFalse(StoreFetch.isMissingFiles(world.second))
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
        // Remove Download compares the names on disk with the version's.
        let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.storeID, staging: world.fetch.staging)
        _ = try await removal.removeDownload(of: world.second, bookID: bookID, mayDownload: true)
        XCTAssertNil(text(of: "Book.TXT", in: world.second))
    }

    /// The same for tracks in a folder, replaced on the first device by files whose names and folder differ in capitals:
    /// the changed track is fetched, the other stays, one deleted there goes, and one changed here is kept and goes up.
    func testTracksWhoseNamesChangeOnlyTheirCapitalsAreTaken() async throws {
        let world = try await makeWorld()
        let added = try nextVersion(world) { package in
            try FileManager.default.createDirectory(at: package.appendingPathComponent("disc", isDirectory: true), withIntermediateDirectories: true)
            for track in 1...4 { try self.write("Track \(track).", as: "disc/0\(track).mp3", in: package) }
        }
        _ = try await world.fetch.update(package: world.second, to: added.manifestName, takesDerivedText: true)
        let next = try nextVersion(world) { package in
            try FileManager.default.removeItem(at: package.appendingPathComponent("disc/03.mp3"))
            try self.write("Track 1, read again.", as: "disc/01.mp3", in: package)
            try self.write("Track 4, read again by the first device.", as: "disc/04.mp3", in: package)
            for track in ["01", "02", "04"] { try self.respell("disc/\(track).mp3", as: "disc/\(track).MP3", in: package) }
            try self.respell("disc", as: "Disc", in: package)
        }
        try write("Track 4, trimmed on the second device.", as: "disc/04.mp3", in: world.second)

        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
        XCTAssertEqual(outcome.changedPaths, ["Disc/01.MP3", "disc/03.mp3"])
        XCTAssertTrue(outcome.keptLocalChanges)
        // Both devices changed track 4, so the first one's is a kept copy (B161).
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertEqual(try keptFiles(in: world.second), ["Track 4, read again by the first device."])
        XCTAssertEqual(Set(try spelledNames(in: world.second).filter { !PackageFileNames.isKeptDownload($0) }), [Name.book, "Disc"])
        XCTAssertEqual(try spelledNames(in: world.second, folder: "Disc"), ["01.MP3", "02.MP3", "04.MP3"])
        XCTAssertEqual(text(of: "Disc/01.MP3", in: world.second), "Track 1, read again.")
        XCTAssertEqual(text(of: "Disc/02.MP3", in: world.second), "Track 2.")
        XCTAssertEqual(text(of: "Disc/04.MP3", in: world.second), "Track 4, trimmed on the second device.")
        // What goes up next is the track changed here, and no deletion.
        XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
        let merged = try world.secondBackup.back(up: world.second, bookID: bookID)
        XCTAssertEqual(merged.manifest.files.filter(\.isBookFile).map(\.path), ["Disc/01.MP3", "Disc/02.MP3", "Disc/04.MP3", Name.book])
    }

    /// A stop after the files took their new capitals and before the pointer did: the next update goes on from there.
    func testAStopAfterTheCapitalsChangedGoesOn() async throws {
        let world = try await makeWorld()
        let reloaded = "The book, reloaded from its address with a new chapter."
        let next = try nextVersion(world) { package in
            try self.respell(Name.book, as: "Book.TXT", in: package)
            try self.write(reloaded, as: "Book.TXT", in: package)
        }
        try respell(Name.book, as: "Book.TXT", in: world.second)
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertFalse(outcome.keptLocalChanges)
        XCTAssertEqual(text(of: "Book.TXT", in: world.second), reloaded)
        XCTAssertEqual(try spelledNames(in: world.second), ["Book.TXT"])
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// On a volume that tells capitals apart, as the iPhone's does, the two names are two files: one comes, one goes.
    func testNamesThatLeadToTwoFilesAreTwoFiles() throws {
        func file(_ path: String, _ digest: String) -> StoreManifest.File {
            StoreManifest.File(path: path, sha256: digest, blob: digest + ".txt", role: "content", size: 1)
        }
        let before = StoreManifest(formatVersion: 1, bookID: bookID, files: [file("book.txt", "a")])
        let after = StoreManifest(formatVersion: 1, bookID: bookID, files: [file("Book.txt", "b")])
        let pointer = StorePointer(
            formatVersion: 1, storeID: UUID(), bookID: bookID, manifest: "before", uploaded: "before",
            files: before.files.map { $0.pointerEntry(here: true, modified: 1) }
        )
        /// The plan where each path leads to the file `numbers` gives it, all of them with the first version's bytes.
        func plan(_ numbers: [String: UInt64]) -> StoreUpdatePlan {
            StoreUpdatePlan.make(
                from: pointer, to: after, takesDerivedText: false, mayBeOlder: { _, _ in true }, fileNumber: { numbers[$0] }, added: { [] }
            ) { path in
                numbers[path] == nil ? .missing : .holding(sha256: "a")
            }
        }
        let apart = plan(["book.txt": 1])
        XCTAssertEqual(apart.fetch.map(\.path), ["Book.txt"])
        XCTAssertEqual(apart.remove, ["book.txt"])
        XCTAssertEqual(apart.respelled, [:])
        let together = plan(["book.txt": 1, "Book.txt": 1])
        XCTAssertEqual(together.fetch.map(\.path), ["Book.txt"])
        XCTAssertEqual(together.remove, [])
        XCTAssertEqual(together.respelled, ["book.txt": "Book.txt"])
    }

    /// A book of several files opens by one name, the one its import gave the row: the folder its tracks are in, an RTFD
    /// document, or the file that stands for a DAISY book. A fetch and an update gave the row the first file instead, so
    /// no track played. Beside an EPUB, the first was the copy that a stopped save had left (B182). The backup's scan
    /// finds a row left so, and the update it asks for mends it and reads nothing.
    func testABookOfSeveralFilesOpensByTheNameItsImportGaveIt() async throws {
        let books = [
            "audio": ["audio/01.mp3", "audio/02.mp3", "audio/manifest.json"],
            "Notes.rtfd": ["Notes.rtfd/A Picture.png", "Notes.rtfd/TXT.rtf"],
            "ncc.html": ["chapter 1.html", "chapter 1.mp3", "ncc.html"],
            "Tide Tables.opf": ["Audio/01.mp3", "Contents.xml", "Tide Tables.opf"],
            "Harbour.epub": ["0B5F0C3E-6D0A-4A58-9C1B-2F1D7C9E5A11.epub", "Harbour.epub"],
            "7A3D9E51-0F42-4C7B-8D15-93B6E2A4F08C.epub": ["7A3D9E51-0F42-4C7B-8D15-93B6E2A4F08C.epub"]
        ]
        for (name, files) in books {
            let world = try await makeWorld()
            let next = try nextVersion(world) { package in
                try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book))
                for file in files {
                    let folder = package.appendingPathComponent(file).deletingLastPathComponent()
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try self.write("What \(file) holds.", as: file, in: package)
                }
            }
            let updated = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true, source: Name.book)
            XCTAssertEqual(updated.contentPath, name)
            let placeholder = try makeSandboxDirectory("store-update-several")
            try StoreFetch.write(
                StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: next.manifestName, manifest: next.manifest), in: placeholder
            )
            let fetched = try await world.fetch.fetch(package: placeholder)
            XCTAssertEqual(fetched, name)

            let reads = world.drive.readLimits.count
            for wrong in files.map({ ($0 as NSString).lastPathComponent }) where wrong != name {
                XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName, source: wrong), .holdsAnotherVersion, wrong)
                let mended = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true, source: wrong)
                XCTAssertEqual(mended, StoreUpdateOutcome(contentPath: name, changedContent: true), wrong)
            }
            XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName, source: name), .unchanged, name)
            let settled = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true, source: name)
            XCTAssertEqual(settled, StoreUpdateOutcome(contentPath: nil), name)
            XCTAssertEqual(world.drive.readLimits.count, reads, "nothing is read for it")
        }
    }

    /// TextMouth can stop after an update ended and before the library saved the book's row, which then names a file
    /// that is gone: the book couldn't be opened again. The next sync gives the row the name, whether or not it asks for
    /// the version again. What a person put here or deleted here since is no such row, and goes up.
    func testARowAStopLeftBehindIsMended() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { package in
            try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book))
            try self.write("The second edition.", as: "Second Edition.txt", in: package)
        }
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, source: Name.book)
        /// What the backup's scan finds for a row naming `source`.
        func look(_ source: String) -> StoreBackupLook {
            self.look(world.second, world, recorded: next.manifestName, held: next.manifestName, source: source)
        }
        XCTAssertEqual(look(Name.book), .holdsAnotherVersion)
        let mended = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, source: Name.book)
        XCTAssertEqual(mended, StoreUpdateOutcome(contentPath: "Second Edition.txt", changedContent: true))
        XCTAssertEqual(look("Second Edition.txt"), .unchanged)

        try write("The third edition.", as: "Third Edition.txt", in: world.second)
        XCTAssertEqual(look("Third Edition.txt"), .changed, "Replace Existing's new file, which no version lists yet")
        try deleteInTextMouth(["Second Edition.txt"], in: world.second)
        XCTAssertEqual(look("Second Edition.txt"), .changed, "the book's file, deleted here")
        XCTAssertEqual(look("Third Edition.txt"), .changed)
    }

    /// So it is with an audiobook whose tracks came in a folder of another name, or as one file. Their old folder stays, and
    /// the row went on naming it, though it was empty. A folder that still holds a track is the book's.
    func testARowLeftAtAnEmptiedFolderIsMended() async throws {
        for name in ["Reels", "tapes.m4b"] {
            let world = try await makeWorld()
            /// Gives the first device's book the files `new`, which hold `text`, in the place of `old`, and sends that.
            func replace(_ old: [String], with new: [String], holding text: String) throws -> StoreBackupResult {
                try nextVersion(world) { package in
                    for path in new {
                        let folder = package.appendingPathComponent(path).deletingLastPathComponent()
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        try self.write(text, as: path, in: package)
                    }
                    try deleteInTextMouth(old, in: package)
                }
            }
            let tracks = ["Tapes/1.mp3", "Tapes/2.mp3"], came = name == "Reels" ? ["Reels/1.mp3", "Reels/2.mp3"] : [name]
            let first = try replace([Name.book], with: tracks, holding: "A track.")
            let opened = try await world.fetch.update(package: world.second, to: first.manifestName, takesDerivedText: true, source: Name.book)
            XCTAssertEqual(opened.contentPath, "Tapes", name)
            let next = try replace(tracks, with: came, holding: "Another reading.")
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true, source: "Tapes")
            XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName, source: "Tapes"), .holdsAnotherVersion, name)
            let mended = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true, source: "Tapes")
            XCTAssertEqual(mended, StoreUpdateOutcome(contentPath: name, changedContent: true))

            try write("A track that the listener added.", as: "Tapes/3.mp3", in: world.second)
            XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName, source: "Tapes"), .changed, name)
        }
    }

    /// A dropped file in a folder that can't be read isn't taken for one already gone: it would stay behind, and go up
    /// as a file added here. The update changes nothing, and a later one, once the folder can be read, removes it.
    func testADroppedFileThatCannotBeLookedAtPutsTheUpdateOff() async throws {
        let world = try await makeWorld()
        let folder = world.second.appendingPathComponent("disc", isDirectory: true)
        let added = try nextVersion(world) { package in
            try FileManager.default.createDirectory(at: package.appendingPathComponent("disc", isDirectory: true), withIntermediateDirectories: true)
            try self.write("Track 1.", as: "disc/01.mp3", in: package)
        }
        _ = try await world.fetch.update(package: world.second, to: added.manifestName, takesDerivedText: true)
        let next = try nextVersion(world) { package in
            try FileManager.default.removeItem(at: package.appendingPathComponent("disc"))
            try self.write("Track 1, in one file.", as: "whole.mp3", in: package)
        }
        let before = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
            XCTFail("the dropped track could not be looked at")
        } catch {}
        XCTAssertEqual(StoreFetch.pointer(in: world.second), before)
        XCTAssertNil(text(of: "whole.mp3", in: world.second))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
        XCTAssertNil(text(of: "disc/01.mp3", in: world.second))
        XCTAssertEqual(text(of: "whole.mp3", in: world.second), "Track 1, in one file.")
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// Another device's version comes to a book in which a power cut left one file empty, cut short or with zeros in it
    /// (B174). What is left of that file is no change made here: where the version changed the file, the new one comes;
    /// where it dropped the file, that goes; and where it left the file alone, the good one comes back, at once or with
    /// the next download. None of it goes up.
    func testAnotherDevicesVersionTakesThePlaceOfWhatAPowerCutLeft() async throws {
        for cut in PowerCut.allCases {
            for (change, book, other) in [("changed", "A new edition.", nil), ("dropped", nil, "The book, under another name."), ("left alone", "", nil)] as [(String, String?, String?)] {
                let world = try await makeWorld(), place = world.second.appendingPathComponent(Name.book), told = "\(change), \(cut)"
                let whole = try nextVersion(world) { try PowerCut.whole.write(to: $0.appendingPathComponent(Name.book)) }
                _ = try await world.fetch.update(package: world.second, to: whole.manifestName, takesDerivedText: false)
                let next = try nextVersion(world) { package in
                    if let other { try self.write(other, as: "edition.txt", in: package) }
                    if book == nil { try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book)) }
                    if let book, !book.isEmpty { try self.write(book, as: Name.book, in: package) }
                    try self.write("{\"pictures\":2}", as: Name.descriptions, in: package)
                }
                try cut.strike(place)

                let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
                XCTAssertFalse(outcome.keptLocalChanges, told)
                XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":2}", told)
                XCTAssertEqual(text(of: "edition.txt", in: world.second), other, told)
                if change == "left alone" {
                    if PowerCut.toNothing.contains(cut) {
                        XCTAssertThrowsError(try world.secondBackup.back(up: world.second, bookID: bookID), told)
                        try await world.fetch.fetch(package: world.second)
                    }
                    XCTAssertEqual(try Data(contentsOf: place), PowerCut.whole, told)
                } else {
                    XCTAssertEqual(text(of: Name.book, in: world.second), book, told)
                }
                XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), told)
                XCTAssertEqual(try world.secondBackup.back(up: world.second, bookID: bookID).manifestName, next.manifestName, told)
            }
        }
    }

    /// While a doubtful file can't be compared, another device's version waits as well: taken now, it would leave the
    /// file under the new version's name, as a change to send.
    func testAnUpdateWaitsWhileADoubtfulFileCannotBeCompared() async throws {
        let world = try await makeWorld(), place = world.second.appendingPathComponent(Name.book)
        let whole = try nextVersion(world) { try PowerCut.whole.write(to: $0.appendingPathComponent(Name.book)) }
        _ = try await world.fetch.update(package: world.second, to: whole.manifestName, takesDerivedText: false)
        let next = try nextVersion(world) { try self.write("A new edition.", as: Name.book, in: $0) }
        try PowerCut.cutShort.strike(place)
        let blob = try XCTUnwrap(whole.manifest.files.first { $0.path == Name.book }).blob
        world.drive.setNotDownloaded(blob)
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTFail("the update went on")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, whole.manifestName)
        world.drive.setNotDownloaded(blob, false)
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: Name.book, in: world.second), "A new edition.")
    }

    /// A TextMouth before 0.6.11 still sends the files that a power cut emptied (B174). A device that knows them with
    /// bytes in them keeps the good ones, or downloads those where the book is away, and sends them again, which heals
    /// the other device. A file it doesn't know, or knows as empty, is empty by right.
    func testEmptiedFilesFromAnOlderTextMouthLeaveTheGoodOnesHere() async throws {
        let versions = [(false, [Name.book, Name.descriptions]), (true, [Name.book, Name.descriptions]), (false, [Name.descriptions]), (true, [Name.descriptions])]
        for (isAway, names) in versions {
            let world = try await makeWorld(), told = "\(names), \(isAway ? "away" : "here")"
            let emptied = try nextVersion(world) { package in
                // With no pointer, the backup knows no more of the files than an older one's.
                try FileManager.default.removeItem(at: package.appendingPathComponent(StorePointer.fileName))
                for name in names + ["empty.txt"] { try self.write("", as: name, in: package) }
            }
            XCTAssertEqual(emptied.manifest.files.filter { $0.size == 0 }.map(\.path), names + ["empty.txt"])
            if isAway {
                let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.storeID, staging: world.fetch.staging)
                _ = try await removal.removeDownload(of: world.second, bookID: bookID, mayDownload: true)
                for file in try world.drive.list(world.fetch.folder.bookFolder(bookID)) { world.drive.setNotDownloaded(file.name, false) }
            }

            let known = try XCTUnwrap(StoreFetch.pointer(in: world.second))
            let read = try await world.fetch.readManifest(named: emptied.manifestName, for: known, in: world.second)
            XCTAssertEqual(read.manifest.files.map(\.role), emptied.manifest.files.map(\.role), told)
            _ = try await world.fetch.update(package: world.second, to: emptied.manifestName, takesDerivedText: false)
            if isAway { try await world.fetch.fetch(package: world.second) }
            XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.", told)
            XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":1}", told)
            XCTAssertEqual(text(of: "empty.txt", in: world.second), "", told)

            XCTAssertTrue(hasChange(world.second, world, recorded: emptied.manifestName, held: emptied.manifestName), told)
            let healed = try world.secondBackup.back(up: world.second, bookID: bookID)
            XCTAssertEqual(healed.manifest.files.filter { $0.size == 0 }.map(\.path), ["empty.txt"], told)
            let firstFetch = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.fetch.staging)
            _ = try await firstFetch.update(package: world.first, to: healed.manifestName, takesDerivedText: false)
            XCTAssertEqual(text(of: Name.book, in: world.first), "The book, as it was first imported.", told)
            XCTAssertEqual(text(of: Name.descriptions, in: world.first), "{\"pictures\":1}", told)
            for package in [world.first, world.second] {
                XCTAssertFalse(hasChange(package, world, recorded: healed.manifestName, held: healed.manifestName), told)
            }
        }
    }

    /// An audiobook's index comes with its changed file.
    func testAnAudiobooksIndexComesWithItsFile() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { package in
            try self.write("The recording, trimmed in the audio editor.", as: Name.book, in: package)
            try self.write("{\"index\":2,\"seconds\":61}", as: Name.index, in: package)
        }
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
        XCTAssertEqual(outcome.changedPaths, [Name.book, Name.index])
        XCTAssertEqual(text(of: Name.index, in: world.second), "{\"index\":2,\"seconds\":61}")
        // With no change to the book's own file, the index stays this device's.
        let third = try nextVersion(world) { package in
            try self.write("{\"index\":3}", as: Name.index, in: package)
            try self.write("{\"pictures\":4,\"described\":\"a quay\"}", as: Name.descriptions, in: package)
        }
        let second = try await world.fetch.update(package: world.second, to: third.manifestName, takesDerivedText: true)
        XCTAssertEqual(second.changedPaths, [Name.descriptions])
        XCTAssertEqual(text(of: Name.index, in: world.second), "{\"index\":2,\"seconds\":61}")
    }

    /// A new recording comes without its index or its text when their copies in the sync folder are damaged for good
    /// (B275). The old index goes, since it tells of the old recording and nothing here would notice. The next opening
    /// makes one of the new recording, and there is nothing to send, until this device's next change brings its own.
    func testAnAudiobookUpdatesWithoutADamagedReading() async throws {
        for damaged in [[Name.index], [Name.text], [Name.index, Name.text]] {
            let world = try await makeWorld()
            let next = try nextVersion(world) { package in
                try self.write("The recording, trimmed in the audio editor.", as: Name.book, in: package)
                try self.write("{\"index\":2,\"seconds\":61}", as: Name.index, in: package)
                try self.write("The text of the trimmed recording.", as: Name.text, in: package)
            }
            for name in damaged {
                let entry = try XCTUnwrap(next.manifest.files.first { $0.path == name })
                try world.drive.write(Data("cut".utf8), to: world.backup.folder.bookFolder(bookID).appendingPathComponent(entry.blob), replacing: true)
            }
            let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
            XCTAssertTrue(outcome.changedContent, "\(damaged)")
            XCTAssertEqual(text(of: Name.book, in: world.second), "The recording, trimmed in the audio editor.")
            XCTAssertEqual(text(of: Name.index, in: world.second), damaged.contains(Name.index) ? nil : "{\"index\":2,\"seconds\":61}", "\(damaged)")
            XCTAssertEqual(
                text(of: Name.text, in: world.second),
                damaged.contains(Name.text) ? "The second device's own, longer reading of the same book." : "The text of the trimmed recording.", "\(damaged)"
            )
            XCTAssertFalse(StoreFetch.isMissingFiles(world.second), "\(damaged)")
            XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), "\(damaged)")
            try write("{\"index\":2,\"read\":\"here\"}", as: Name.index, in: world.second)
            XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), "\(damaged)")
            // The next change brings this device's own, so the store has a whole version again.
            try write("{\"pictures\":4,\"described\":\"a quay\"}", as: Name.descriptions, in: world.second)
            let whole = try world.secondBackup.back(up: world.second, bookID: bookID)
            for entry in whole.manifest.files {
                let blob = world.backup.folder.bookFolder(bookID).appendingPathComponent(entry.blob)
                XCTAssertEqual(try FileDigest.sha256(of: blob), entry.sha256, "\(entry.path), \(damaged)")
            }
        }
    }

    /// The recording itself is never left out: damaged, it leaves the book as it was.
    func testADamagedRecordingUpdatesNothing() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("The recording, trimmed in the audio editor.", as: Name.book, in: $0) }
        let entry = try XCTUnwrap(next.manifest.files.first { $0.path == Name.book })
        try world.drive.write(Data("cut".utf8), to: world.backup.folder.bookFolder(bookID).appendingPathComponent(entry.blob), replacing: true)
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: true)
            XCTFail("a damaged recording was taken")
        } catch SyncProblem.damaged {}
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.")
        XCTAssertEqual(text(of: Name.index, in: world.second), "{\"index\":1}")
    }

    /// Both devices changed the book, in different files: each change stands, and the second device then
    /// uploads the two together.
    func testBothChangedDifferentFiles() async throws {
        let world = try await makeWorld()
        try write("{\"segments\":[\"spoken on the second device\"]}", as: Name.transcript, in: world.second)
        let next = try nextVersion(world) { try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: $0) }
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions])
        XCTAssertEqual(text(of: Name.transcript, in: world.second), "{\"segments\":[\"spoken on the second device\"]}")
        XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), "the transcript has yet to go up")
        let merged = try world.secondBackup.back(up: world.second, bookID: bookID)
        XCTAssertNotEqual(merged.manifestName, next.manifestName)
        XCTAssertTrue(merged.manifest.files.contains { $0.path == Name.transcript })
        XCTAssertEqual(
            merged.manifest.files.first { $0.path == Name.descriptions }?.sha256,
            next.manifest.files.first { $0.path == Name.descriptions }?.sha256
        )
        // The first device takes the merged version, and both are quiet.
        let firstFetch = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.fetch.staging.appendingPathComponent("first"))
        let back = try await firstFetch.update(package: world.first, to: merged.manifestName, takesDerivedText: false)
        XCTAssertEqual(back.changedPaths, [Name.transcript])
        XCTAssertFalse(hasChange(world.first, world, recorded: merged.manifestName, held: merged.manifestName))
        XCTAssertFalse(hasChange(world.second, world, recorded: merged.manifestName, held: merged.manifestName))
    }

    /// Both devices changed the same file: the one not uploaded yet is never written over. It stays in use and goes up as
    /// the next version, and the other device's is kept beside it (B369).
    func testBothChangedTheSameFile() async throws {
        let world = try await makeWorld()
        try write("{\"pictures\":9,\"described\":\"by the second device\"}", as: Name.descriptions, in: world.second)
        let next = try nextVersion(world) { try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: $0) }
        let theirs = try XCTUnwrap(next.manifest.files.first { $0.path == Name.descriptions })
        let reads = world.drive.readNames.count
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(outcome.keptLocalChanges)
        XCTAssertEqual(outcome.changedPaths, [])
        XCTAssertEqual(Array(world.drive.readNames.dropFirst(reads)), [next.manifestName, theirs.blob], "the manifest, and what is kept")
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":9,\"described\":\"by the second device\"}")
        XCTAssertTrue(outcome.usesOwnFile)
        XCTAssertEqual(try keptFiles(in: world.second), ["{\"pictures\":2,\"described\":\"a harbour at dusk\"}"])
        XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
        let merged = try world.secondBackup.back(up: world.second, bookID: bookID)
        XCTAssertNotEqual(merged.manifest.files.first { $0.path == Name.descriptions }?.sha256, theirs.sha256)
        let stored = try world.drive.list(world.backup.folder.bookFolder(bookID)).map(\.name)
        XCTAssertTrue(stored.contains(theirs.blob), "the other device's descriptions are still in the store")
        XCTAssertTrue(stored.contains(next.manifestName))
    }

    /// The second device copied its change, and the first device's version reached the registers before that
    /// copy was recorded. The second device's pointer still names the version both held, so the update tells
    /// the two changes apart: it takes the first device's descriptions, keeps its own transcript, and the two go
    /// up together. Had the pointer named the second device's copy, nothing would say which file it changed,
    /// and its old descriptions would have gone up over the first device's on every device.
    func testACopyThatLostTheRaceTakesTheOtherDevicesChange() async throws {
        let world = try await makeWorld()
        try write("{\"segments\":[\"spoken on the second device\"]}", as: Name.transcript, in: world.second)
        let own = try world.secondBackup.back(up: world.second, bookID: bookID)
        XCTAssertTrue(own.manifest.files.contains { $0.path == Name.transcript })
        XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, world.manifest, "the copy is not recorded yet")
        let next = try nextVersion(world) { try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: $0) }
        // The first device's record won the race: the second device's copy is not recorded, and it takes that version.
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions])
        XCTAssertFalse(outcome.keptLocalChanges, "the second device never changed the descriptions")
        XCTAssertEqual(
            text(of: Name.descriptions, in: world.second), "{\"pictures\":2,\"described\":\"a harbour at dusk\"}",
            "the first device's descriptions, not the old ones the second device's copy held"
        )
        XCTAssertEqual(text(of: Name.transcript, in: world.second), "{\"segments\":[\"spoken on the second device\"]}")
        XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), "the transcript has yet to go up")
        let merged = try world.secondBackup.back(up: world.second, bookID: bookID)
        XCTAssertEqual(
            merged.manifest.files.first { $0.path == Name.descriptions }?.sha256,
            next.manifest.files.first { $0.path == Name.descriptions }?.sha256
        )
        XCTAssertTrue(merged.manifest.files.contains { $0.path == Name.transcript })
    }

    /// Another device's version comes to a book that lacks a file here. One that TextMouth deleted, and has yet to send,
    /// stays deleted and goes up next (B38); one that went missing is away, and a download brings it back (B203).
    func testAnotherDevicesVersionKeepsWhatIsKnownOfAGoneFile() async throws {
        for isDeleted in [true, false] {
            let world = try await makeWorld()
            try FileManager.default.removeItem(at: world.second.appendingPathComponent(Name.descriptions))
            if isDeleted { StoreFetch.noteDeleted([Name.descriptions], in: world.second) }
            let next = try nextVersion(world) { try self.write("The book, with a new chapter.", as: Name.book, in: $0) }
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(text(of: Name.book, in: world.second), "The book, with a new chapter.")
            XCTAssertEqual(StoreFetch.isMissingFiles(world.second), !isDeleted)
            XCTAssertEqual(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), isDeleted)
            if isDeleted {
                let merged = try world.secondBackup.back(up: world.second, bookID: bookID)
                XCTAssertFalse(merged.manifest.files.contains { $0.path == Name.descriptions })
            } else {
                try await world.fetch.fetch(package: world.second)
                XCTAssertEqual(text(of: Name.descriptions, in: world.second), text(of: Name.descriptions, in: world.first))
            }
        }
    }

    /// A freed book stays freed: its file is named by the new version and not fetched, while the small
    /// files that are here follow. A later fetch brings the new file.
    func testAFreedBooksFileStaysAway() async throws {
        let world = try await makeWorld()
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        pointer.files = pointer.files.map { entry in
            var entry = entry
            if entry.path == Name.book { entry.onThisDevice = false }
            return entry
        }
        try StoreFetch.write(pointer, in: world.second)
        try FileManager.default.removeItem(at: world.second.appendingPathComponent(Name.book))
        let next = try nextVersion(world) { package in
            try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: package)
            try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: package)
        }
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.descriptions])
        XCTAssertTrue(outcome.changedContent, "the row follows the new file though it is away")
        XCTAssertNil(text(of: Name.book, in: world.second))
        XCTAssertTrue(StoreFetch.isMissingFiles(world.second))
        try await world.fetch.fetch(package: world.second)
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, reloaded from its address with a new chapter.")
        XCTAssertFalse(StoreFetch.isMissingFiles(world.second))
    }

    /// A second device publishes another version while a stopped removal
    /// has left the file marked away. Even after a failed fetch, only the
    /// old version may be replaced. A local save goes to the next backup.
    func testFetchAfterStoppedRemovalDistinguishesTheOldVersionFromALaterSave() async throws {
        for edited in [false, true] {
            let world = try await makeWorld()
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
            pointer.files = pointer.files.map { entry in
                var entry = entry
                if entry.path == Name.book { entry.onThisDevice = false }
                return entry
            }
            try StoreFetch.write(pointer, in: world.second)
            let remote = "The new shipping schedule arrived by post."
            let local = "The noon sailing was cancelled."
            let next = try nextVersion(world) { try self.write(remote, as: Name.book, in: $0) }
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            let blob = try XCTUnwrap(next.manifest.files.first { $0.path == Name.book }?.blob)
            world.drive.setNotDownloaded(blob)
            do {
                try await world.fetch.fetch(package: world.second)
                XCTFail("The old file was mistaken for a local edit")
            } catch {
                XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased()))
            }
            if edited { try write(local, as: Name.book, in: world.second) }
            world.drive.setNotDownloaded(blob, false)
            try await world.fetch.fetch(package: world.second)
            XCTAssertEqual(text(of: Name.book, in: world.second), edited ? local : remote)
            XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName), edited ? .changed : .unchanged)
        }
    }

    /// The new version drops a file that a stopped removal marked away and left here. It goes: kept, it would
    /// look like a file added on this device and come back on every other. A save made in it since stays.
    func testADroppedFileAStoppedRemovalLeftHereGoes() async throws {
        let saved = "The harbour office struck out the noon sailing."
        for edited in [false, true] {
            let world = try await makeWorld()
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
            pointer.files = pointer.files.map { entry in
                var entry = entry
                if entry.path == Name.book { entry.onThisDevice = false }
                return entry
            }
            try StoreFetch.write(pointer, in: world.second)
            if edited { try write(saved, as: Name.book, in: world.second) }
            // The first device replaces the book with a file of another name.
            let next = try nextVersion(world) { package in
                try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book))
                try self.write("<p>The timetable, as a page.</p>", as: "page.html", in: package)
            }

            let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertTrue(outcome.changedContent)
            XCTAssertEqual(outcome.keptLocalChanges, edited)
            XCTAssertEqual(text(of: Name.book, in: world.second), edited ? saved : nil)

            try await world.fetch.fetch(package: world.second)
            XCTAssertEqual(text(of: "page.html", in: world.second), "<p>The timetable, as a page.</p>")
            XCTAssertEqual(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), edited)
        }
    }

    /// The first file landed, but the app stopped before even one
    /// pointer entry was marked present. A new name must retire the old
    /// file without downloading the new one until the listener asks.
    func testADroppedFirstFileIsCheckedEvenWhenEveryEntrySaysAway() async throws {
        let world = try await makeWorld()
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        for index in pointer.files.indices {
            pointer.files[index].onThisDevice = false
        }
        try StoreFetch.write(pointer, in: world.second)
        let next = try nextVersion(world) { package in
            try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book))
            try self.write("The new text", as: "edition.txt", in: package)
        }

        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)

        XCTAssertNil(text(of: Name.book, in: world.second))
        XCTAssertNil(text(of: "edition.txt", in: world.second))
        XCTAssertTrue(StoreFetch.isMissingFiles(world.second))
        try await world.fetch.fetch(package: world.second)
        XCTAssertEqual(text(of: "edition.txt", in: world.second), "The new text")
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// A local save can come after the plan, while another device's
    /// replacement is downloading. Neither replacement nor removal may
    /// use the old plan. The next update keeps the save.
    func testAnUpdateRechecksBothReplacementsAndRemovalsAfterDownloading() async throws {
        for dropped in [false, true] {
            let world = try await makeWorld()
            if dropped {
                // A stopped Remove Download left this file marked away.
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
                let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == Name.book })
                pointer.files[index].onThisDevice = false
                try StoreFetch.write(pointer, in: world.second)
            }
            let next = try nextVersion(world) { package in
                if dropped {
                    // The book's file came under another name, which drops this one.
                    try FileManager.default.moveItem(
                        at: package.appendingPathComponent(Name.book), to: package.appendingPathComponent("edition.txt")
                    )
                } else {
                    try self.write("Their edition", as: Name.book, in: package)
                }
                try self.write("New descriptions", as: Name.descriptions, in: package)
            }
            let local = world.second.appendingPathComponent(Name.book)
            let saved = "Corrected on this Mac while waiting"
            do {
                _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, mayReplace: {
                    do {
                        try Data(saved.utf8).write(to: local)
                        return true
                    } catch {
                        XCTFail("Could not save the test edit: \(error)")
                        return false
                    }
                })
                XCTFail("A stale plan was applied")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(text(of: Name.book, in: world.second), saved)
            XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, world.manifest)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [])
            let retry = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertTrue(retry.keptLocalChanges)
            XCTAssertEqual(text(of: Name.book, in: world.second), saved)
        }
    }

    /// A save that comes after its file was read for the last time, here while the next file is read, is neither written
    /// over nor deleted (B263). The update stops with the package as it was, and the next one keeps the save. An editor
    /// that opened once sync had its last answer can save so late, and on the Mac any program can.
    func testASaveAfterTheLastReadingOutlivesTheUpdate() async throws {
        let saved = "Corrected here at the last moment"
        for dropped in [false, true] {
            let world = try await makeWorld()
            let next = try nextVersion(world) { package in
                if dropped {
                    // Both go: a plan reads the files that stay first, and the descriptions must come after the book's file.
                    try FileManager.default.moveItem(
                        at: package.appendingPathComponent(Name.book), to: package.appendingPathComponent("edition.txt")
                    )
                    try FileManager.default.removeItem(at: package.appendingPathComponent(Name.descriptions))
                } else {
                    try self.write("Their edition", as: Name.book, in: package)
                    try self.write("New descriptions", as: Name.descriptions, in: package)
                }
            }
            // The descriptions are read after the book's file, and are the same before and after, with the pipe's date.
            let book = world.second.appendingPathComponent(Name.book)
            let descriptions = world.second.appendingPathComponent(Name.descriptions)
            let old = try XCTUnwrap(text(of: Name.descriptions, in: world.second))
            let same = try makeSandboxDirectory("the-same").appendingPathComponent(Name.descriptions)
            try Data(old.utf8).write(to: same)
            try FileManager.default.setAttributes([.modificationDate: Self.pipeDate], ofItemAtPath: same.path)
            do {
                _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, mayReplace: {
                    StoreUpdateTests.replace(descriptions, by: same, whileItIsReadAs: old) {
                        try? Data(saved.utf8).write(to: book, options: .atomic)
                    }
                })
                XCTFail("The update went on over a save, dropped: \(dropped)")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(text(of: Name.book, in: world.second), saved, "dropped: \(dropped)")
            XCTAssertEqual(text(of: Name.descriptions, in: world.second), old, "nothing moved in, dropped: \(dropped)")
            XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, world.manifest)
            let retry = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertTrue(retry.keptLocalChanges)
            XCTAssertEqual(text(of: Name.book, in: world.second), saved, "dropped: \(dropped)")
        }
    }

    // Only a Debug build tells a test of these moments (`StoreFetch.atStep`).
    #if DEBUG
    /// A save can come after even the last look at its file, just before the update replaces or drops it (B350), and another
    /// one while the first gets its place back. Neither is lost: one has the file's name, and the other is a kept copy.
    func testASaveAtTheLastMomentOutlivesTheUpdate() async throws {
        let saved = "Corrected here at the last moment", again = "And corrected once more"
        for (dropped, twice) in [(false, false), (true, false), (false, true), (true, true)] {
            let world = try await makeWorld(), told = "dropped: \(dropped), twice: \(twice)"
            let next = try nextVersion(world) { package in
                if dropped { try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book)) }
                try self.write("Their edition", as: dropped ? "edition.txt" : Name.book, in: package)
            }
            var fetch = world.fetch
            fetch.atStep = { step, place in
                guard place.lastPathComponent == Name.book, step == .lookedAt || step == .puttingBack && twice else { return }
                try? Data((step == .lookedAt ? saved : again).utf8).write(to: place, options: .atomic)
            }
            do {
                _ = try await fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
                XCTFail("The update went on over a save, \(told)")
            } catch is StoreFetch.UpdateDeferred {}

            let names = try FileManager.default.contentsOfDirectory(atPath: world.second.path)
            let texts = names.filter { $0 == Name.book || PackageFileNames.isKeptDownload($0) }.map { text(of: $0, in: world.second) }
            XCTAssertEqual(Set(texts), twice ? [saved, again] : [saved], told)
            XCTAssertEqual(names.filter { $0.contains(".nosync") }, [], "a file is left under a private name, \(told)")
            XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, world.manifest, told)
            // The next update keeps the save as it does any change made here, and the other device's file as a copy.
            let inUse = text(of: Name.book, in: world.second)
            let retry = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertTrue(retry.keptBothFiles && retry.usesOwnFile, told)
            XCTAssertEqual(text(of: Name.book, in: world.second), inUse, told)
            XCTAssertTrue(try keptFiles(in: world.second).contains("Their edition"), told)
            let sent = try world.secondBackup.back(up: world.second, bookID: bookID)
            XCTAssertEqual(sent.manifest.files.filter(\.isBookFile).map(\.path), [Name.book], told)
        }
    }

    /// A stop just before the old file goes, which has a private name by then (B350). The next update goes on from there, and
    /// neither it nor a backup takes what was left for a file of the book's, or anything for a change made here.
    func testAStopBeforeTheOldFileGoesLosesNothing() async throws {
        for dropped in [false, true] {
            let world = try await makeWorld(), name = dropped ? "edition.txt" : Name.book
            let next = try nextVersion(world) { package in
                if dropped { try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book)) }
                try self.write("Their edition", as: name, in: package)
            }
            // A stop does nothing more, so the update goes on with a copy of the package as that moment left it.
            let package = world.second, stopped = package.deletingLastPathComponent().appendingPathComponent("Stopped.tmb")
            var fetch = world.fetch
            fetch.atStep = { step, place in
                guard step == .setAside, place.lastPathComponent == Name.book else { return }
                try? FileManager.default.copyItem(at: package, to: stopped)
            }
            _ = try await fetch.update(package: package, to: next.manifestName, takesDerivedText: false)
            let left = try FileManager.default.contentsOfDirectory(atPath: stopped.path).filter { $0.contains(".nosync") }
            XCTAssertEqual(left.map { text(of: $0, in: stopped) }, ["The book, as it was first imported."], "dropped: \(dropped)")

            let outcome = try await world.fetch.update(package: stopped, to: next.manifestName, takesDerivedText: false)
            XCTAssertFalse(outcome.keptLocalChanges || outcome.keptBothFiles, "dropped: \(dropped)")
            for place in [package, stopped] {
                XCTAssertEqual(text(of: name, in: place), "Their edition", "dropped: \(dropped)")
                XCTAssertEqual(text(of: Name.book, in: place), dropped ? nil : "Their edition")
                XCTAssertEqual(StoreFetch.pointer(in: place)?.files.map(\.path), StoreFetch.pointer(in: world.first)?.files.map(\.path))
                XCTAssertEqual(try world.secondBackup.back(up: place, bookID: bookID).manifestName, next.manifestName, "dropped: \(dropped)")
            }
        }
    }

    /// The new file has the old one's tags. The old one may be read-only, and have another name elsewhere, whose file stays as
    /// it is (B340). So does a file that gets its place back.
    func testAnUpdateReplacesAReadOnlyFileThatHasAnotherName() async throws {
        for savedMeanwhile in [false, true] {
            let world = try await makeWorld()
            let next = try nextVersion(world) { try self.write("Their edition", as: Name.book, in: $0) }
            let file = world.second.appendingPathComponent(Name.book)
            let other = world.second.deletingLastPathComponent().appendingPathComponent("Other.txt")
            // The system keeps the Finder's tags as it keeps this.
            let tag = KeptCopyNote(path: Name.book, version: "a tag")
            tag.write(on: file)
            try FileManager.default.linkItem(at: file, to: other)
            XCTAssertEqual(chmod(file.path, 0o444), 0)
            let old = try Data(contentsOf: other)
            var fetch = world.fetch
            fetch.atStep = { step, place in
                // A new date is all that a save of the same words changes.
                if savedMeanwhile, step == .lookedAt { utimes(place.path, nil) }
            }
            do {
                _ = try await fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
                XCTAssertFalse(savedMeanwhile)
            } catch is StoreFetch.UpdateDeferred { XCTAssertTrue(savedMeanwhile) }

            XCTAssertEqual(try Data(contentsOf: file), savedMeanwhile ? old : Data("Their edition".utf8))
            XCTAssertEqual(KeptCopyNote(on: file), tag)
            XCTAssertEqual(FileManager.default.isWritableFile(atPath: file.path), !savedMeanwhile)
            XCTAssertEqual(try Data(contentsOf: other), old)
            XCTAssertFalse(FileManager.default.isWritableFile(atPath: other.path))
        }
    }
    #endif

    /// Another program saves over a file while TextMouth reads it and finds the bytes it looks for. The pointer never
    /// takes the save for those bytes, by a date read after them: the next backup finds it, and it goes up.
    func testASaveWhileAFileIsReadIsFoundByTheNextBackup() async throws {
        let winter = "The timetable, with the winter sailings."
        let summer = "The timetable, with the summer sailings."
        for updates in [false, true] {
            let world = try await makeWorld()
            let next = try nextVersion(world) { try self.write(winter, as: Name.book, in: $0) }
            let file = world.second.appendingPathComponent(Name.book)
            let save = try makeSandboxDirectory("a-save").appendingPathComponent(Name.book)
            try Data(summer.utf8).write(to: save)
            if updates {
                // The new version is here, and the pointer doesn't say so, as after a stop. The plan is made twice; the
                // save comes during the second.
                try write(winter, as: Name.book, in: world.second)
                _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, mayReplace: {
                    StoreUpdateTests.replace(file, by: save, whileItIsReadAs: winter)
                })
            } else {
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
                pointer.manifest = next.manifestName
                let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == Name.book })
                pointer.files[index].onThisDevice = false
                try StoreFetch.write(pointer, in: world.second)
                // A download compares only plain files (B127), so no pipe can stand in for this one.
                try write(winter, as: Name.book, in: world.second)
                try FileManager.default.setAttributes([.modificationDate: Self.pipeDate], ofItemAtPath: file.path)
                var fetch = world.fetch
                fetch.digestOfLeftover = { url in
                    let digest = try FileDigest.sha256(of: url)
                    if url.lastPathComponent == file.lastPathComponent { _ = rename(save.path, url.path) }
                    return digest
                }
                try await fetch.fetch(package: world.second)
                XCTAssertFalse(FileManager.default.fileExists(atPath: save.path), "the file was never compared")
            }
            XCTAssertEqual(text(of: Name.book, in: world.second), summer)
            XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, next.manifestName)
            XCTAssertTrue(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName), "updates: \(updates)")
        }
    }

    /// The date of the pipe that stands for a file while it is read, and of a file that is saved over just then.
    private static let pipeDate = Date(timeIntervalSince1970: 1_000_000)

    /// Puts a pipe in the place of `file` that gives its reader `bytes`, with the file `save` moved over it before the
    /// reading ends, after `meanwhile`. False when the pipe can't be made.
    private static func replace(
        _ file: URL, by save: URL, whileItIsReadAs bytes: String, meanwhile: @escaping @Sendable () -> Void = {}
    ) -> Bool {
        try? FileManager.default.removeItem(at: file)
        guard mkfifo(file.path, 0o600) == 0 else { return false }
        // A date of its own, so that it can't be the save's by chance.
        try? FileManager.default.setAttributes([.modificationDate: pipeDate], ofItemAtPath: file.path)
        Thread.detachNewThread {
            // Opening the pipe waits for its reader, which then waits for the bytes.
            guard let pipe = try? FileHandle(forWritingTo: file) else { return }
            meanwhile()
            _ = rename(save.path, file.path)
            try? pipe.write(contentsOf: Data(bytes.utf8))
            try? pipe.close()
        }
        return true
    }

    /// The ways a package can hold a version of the book's file that its pointer does not name: an earlier
    /// TextMouth gave a file it was removing the new version's digest, a placeholder's pointer lists no files,
    /// and a file came in just before the app stopped, so the pointer names the version before it.
    private enum Unnamed: CaseIterable {
        case namedByTheNewDigest, listsNoFiles, arrivedBeforeAStop
    }

    /// An old version the pointer does not name gives way to the newest, whichever way it was left. Taken for
    /// a change made here, it would go up as the next version and put the old book back on every device. A
    /// save the store has never held stays, and goes up.
    func testAFetchReplacesAnyVersionTheStoreHoldsAndKeepsALaterSave() async throws {
        let summer = "The timetable, with the summer sailings."
        let winter = "The timetable, with the winter sailings."
        let saved = "The harbour office struck out the noon sailing."
        for left in Unnamed.allCases {
            for edited in [false, true] {
                let world = try await makeWorld()
                _ = try nextVersion(world) { try self.write(summer, as: Name.book, in: $0) }
                let newest = try nextVersion(world) { try self.write(winter, as: Name.book, in: $0) }
                let newestDigest = try XCTUnwrap(newest.manifest.files.first { $0.path == Name.book }).sha256
                // The pointer waits for the newest version, its book file away, while an earlier one is here.
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
                pointer.manifest = newest.manifestName
                pointer.files = left == .listsNoFiles ? [] : pointer.files.map { entry in
                    guard entry.path == Name.book else { return entry }
                    var entry = entry
                    entry.onThisDevice = false
                    if left == .namedByTheNewDigest { entry.sha256 = newestDigest }
                    return entry
                }
                try StoreFetch.write(pointer, in: world.second)
                if left == .arrivedBeforeAStop { try write(summer, as: Name.book, in: world.second) }
                if edited { try write(saved, as: Name.book, in: world.second) }

                try await world.fetch.fetch(package: world.second)

                XCTAssertEqual(text(of: Name.book, in: world.second), edited ? saved : winter, "\(left)")
                XCTAssertFalse(StoreFetch.isMissingFiles(world.second), "\(left)")
                XCTAssertEqual(
                    hasChange(world.second, world, recorded: newest.manifestName, held: newest.manifestName), edited,
                    "only a save made here is the book's next version: \(left)"
                )
            }
        }
    }

    /// A listener restored an earlier version while offline. Its bytes
    /// are already in the store, which cannot tell who put them here.
    /// Keep the edit locally without publishing it over the latest copy.
    func testAnEditMatchingAnOlderBlobIsKeptBesideTheDownload() async throws {
        let world = try await makeWorld()
        let local = "The corrected table"
        let older = try nextVersion(world) { try self.write(local, as: Name.book, in: $0) }
        let newest = try nextVersion(world) { try self.write("Later dates", as: Name.book, in: $0) }
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        pointer.manifest = newest.manifestName
        let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == Name.book })
        pointer.files[index].onThisDevice = false
        try StoreFetch.write(pointer, in: world.second)
        try write(local, as: Name.book, in: world.second)
        let old = Date(timeIntervalSince1970: 10_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: world.second.appendingPathComponent(Name.book).path)

        try await world.fetch.fetch(package: world.second)
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: world.second).first { $0.kind == .download })
        XCTAssertGreaterThan(copy.date, old)

        let digest = try XCTUnwrap(older.manifest.files.first { $0.path == Name.book }).sha256
        let kept = PackageFileNames.keptDownloadPrefix + digest
        XCTAssertEqual(text(of: kept, in: world.second), local)
        XCTAssertTrue(PackageFileNames.isKeptCopy(kept))
        XCTAssertFalse(FileImportService.isPackageContentName(kept))
        XCTAssertTrue(StoreBackup.isLeftOut(kept))
        XCTAssertEqual(text(of: Name.book, in: world.second), "Later dates")
        XCTAssertFalse(hasChange(world.second, world, recorded: newest.manifestName, held: newest.manifestName))
    }

    /// A placeholder only names the new version, and fetches nothing until it is asked to.
    func testAPlaceholderOnlyNamesTheNewVersion() async throws {
        let world = try await makeWorld()
        let sandbox = try makeSandboxDirectory("store-update-placeholder")
        let placeholder = sandbox.appendingPathComponent("Third.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: placeholder, withIntermediateDirectories: true)
        try write("{\"title\":\"Third\"}", as: Name.record, in: placeholder)
        try StoreFetch.write(
            StorePointer(formatVersion: SyncFormats.currentVersion, storeID: world.storeID, bookID: bookID, manifest: world.manifest, uploaded: nil, files: []),
            in: placeholder
        )
        let next = try nextVersion(world) { try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: $0) }
        let reads = world.drive.readLimits.count
        let outcome = try await world.fetch.update(package: placeholder, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(world.drive.readLimits.count - reads, 1, "only the manifest was read")
        XCTAssertTrue(outcome.changedContent)
        XCTAssertEqual(StoreFetch.pointer(in: placeholder)?.manifest, next.manifestName)
        XCTAssertTrue(StoreFetch.isMissingFiles(placeholder))
        try await world.fetch.fetch(package: placeholder)
        XCTAssertEqual(text(of: Name.book, in: placeholder), "The book, reloaded from its address with a new chapter.")
    }

    /// An update that can't fetch, or may not, leaves the book and its pointer exactly as they were.
    func testAnUpdateThatCannotFetchChangesNothing() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { package in
            try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: package)
            try self.write("{\"pictures\":2,\"described\":\"a harbour at dusk\"}", as: Name.descriptions, in: package)
        }
        let before = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        let blob = try XCTUnwrap(next.manifest.files.first { $0.path == Name.descriptions }).blob
        world.drive.setNotDownloaded(blob)
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTFail("the blob has not downloaded")
        } catch {
            XCTAssertNotNil(error as? SyncProblem)
        }
        world.drive.setNotDownloaded(blob, false)
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false) { _ in false }
            XCTFail("the fetch was not allowed")
        } catch {
            XCTAssertNotNil(error as? StoreFetch.UpdateDeferred)
        }
        // Every file fetched, and the book opened meanwhile: nothing moves in, and nothing is left in staging.
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, mayReplace: { false })
            XCTFail("the book came into use")
        } catch {
            XCTAssertNotNil(error as? StoreFetch.UpdateDeferred)
        }
        let staged = (try? FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path)) ?? []
        XCTAssertEqual(staged, [], "the fetched blobs are gone from staging")
        XCTAssertEqual(StoreFetch.pointer(in: world.second), before)
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.")
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":1}")
    }

    /// A book deleted while another device's version of it arrives stays deleted: no package is made again
    /// for the files to move into.
    func testABookDeletedWhileItsNewVersionArrivesStaysDeleted() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: $0) }
        let package = world.second
        do {
            // The last question is asked once every file is here: the book goes just then.
            _ = try await world.fetch.update(package: package, to: next.manifestName, takesDerivedText: false, mayReplace: {
                try? FileManager.default.removeItem(at: package)
                return true
            })
            XCTFail("the update of a deleted book went on")
        } catch {
            XCTAssertTrue(error is StoreFetch.PackageGone, "\(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [], "nothing is left in staging")
    }

    /// An update that stopped after its files moved in, before its pointer was written, goes on without
    /// fetching them again, and takes nothing for a change of this device's.
    func testAnInterruptedUpdateGoesOn() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: $0) }
        let before = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        // The stop: the pointer is the old one again, over the new file.
        try StoreFetch.write(before, in: world.second)
        let reads = world.drive.readLimits.count
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(world.drive.readLimits.count - reads, 1, "only the manifest was read")
        XCTAssertFalse(outcome.keptLocalChanges)
        XCTAssertEqual(StoreFetch.pointer(in: world.second)?.manifest, next.manifestName)
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))
    }

    /// An update that stops between two files (here the second cannot be written) leaves a pointer that says
    /// what each holds: the file that came in is named by its new digest, under the old manifest's name. A later
    /// version that changes that file again is then taken, never kept as a change of this device's.
    func testAStopBetweenTwoFilesLeavesAPointerThatSaysWhatEachHolds() async throws {
        let world = try await makeWorld()
        let reloaded = "The book, reloaded from its address with a new chapter."
        let next = try nextVersion(world) { package in
            try self.write(reloaded, as: Name.book, in: package)
            try FileManager.default.createDirectory(at: package.appendingPathComponent("notes", isDirectory: true), withIntermediateDirectories: true)
            try self.write("{\"note\":1}", as: "notes/first.json", in: package)
        }
        // A folder that can't be written to stops the update once the book's file has moved in.
        let notes = world.second.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o555])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTFail("the second file could not be written")
        } catch {}
        XCTAssertEqual(text(of: Name.book, in: world.second), reloaded)
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        XCTAssertEqual(
            pointer.files.first { $0.path == Name.book }?.sha256, next.manifest.files.first { $0.path == Name.book }?.sha256,
            "the pointer follows the file that came in"
        )
        XCTAssertEqual(pointer.manifest, world.manifest, "and names the version before until the update ends")
        XCTAssertEqual(
            pointer.arriving?.files.map(\.path), ["notes/first.json"],
            "it says which file was on its way, for a stop between a file and the pointer that follows it"
        )
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path)) ?? [], [], "nothing is left in staging")

        // The first device changes the book again before the second device's next sync.
        let again = "The book, reloaded once more, with a second new chapter."
        let third = try nextVersion(world) { try self.write(again, as: Name.book, in: $0) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path)
        let outcome = try await world.fetch.update(package: world.second, to: third.manifestName, takesDerivedText: false)
        XCTAssertFalse(outcome.keptLocalChanges, "the file that came from the first device is no change of the second's")
        XCTAssertEqual(text(of: Name.book, in: world.second), again)
        XCTAssertEqual(text(of: "notes/first.json", in: world.second), "{\"note\":1}")
    }

    /// A version with two files that could open the book says which one does on its own device, and every other device opens
    /// that one, after an update and after a whole download. They used to open the first by name, which could be a stray
    /// file (B237). A version that doesn't say, or names a file that it lacks, is opened by the first as before.
    func testEveryDeviceOpensTheFileThatTheVersionsOwnDeviceOpens() async throws {
        let world = try await makeWorld()
        let before = try await world.fetch.storedManifest(named: world.manifest, of: bookID)
        XCTAssertNil(before.opens, "a book of one file doesn't say")
        try write("A list that somebody put beside the book.", as: "a list.txt", in: world.first)
        let next = try world.backup.back(up: world.first, bookID: bookID, source: Name.book)
        XCTAssertEqual(next.manifest.opens, Name.book)

        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, source: Name.book)
        XCTAssertEqual(outcome.contentPath, Name.book)
        XCTAssertNotNil(text(of: "a list.txt", in: world.second), "the other file came too")

        let third = world.second.deletingLastPathComponent().appendingPathComponent("Third.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: next.manifestName, manifest: next.manifest), in: third)
        let opened = try await world.fetch.fetch(package: third)
        XCTAssertEqual(opened, Name.book)

        for said in [nil, "gone.txt"] {
            var manifest = next.manifest
            manifest.opens = said
            XCTAssertEqual(manifest.nameToOpen(in: third), "a list.txt")
        }
    }

    /// Someone deletes the book's only file in Finder while another file of theirs lies beside it. That file doesn't become
    /// the book on every device: the deleted one counts as away (B203), a download brings it back, and it is still the one
    /// that opens (B177). So too where the other file was sent before.
    func testAFileBesideADeletedBookDoesNotTakeItsPlace() async throws {
        for isSentBefore in [false, true] {
            let world = try await makeWorld()
            let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
            try write("A list that somebody put beside the book.", as: "a list.txt", in: world.first)
            if isSentBefore {
                let sent = try world.backup.back(up: world.first, bookID: bookID, source: Name.book)
                try world.backup.markUploaded(package: world.first, bookID: bookID, result: sent)
            }
            try FileManager.default.removeItem(at: world.first.appendingPathComponent(Name.book))
            XCTAssertTrue(StoreFetch.isMissingFiles(world.first))
            XCTAssertThrowsError(try world.backup.back(up: world.first, bookID: bookID, source: Name.book), "no version goes up without the book")

            let opened = try await own.fetch(package: world.first)
            XCTAssertEqual(opened, Name.book)
            XCTAssertNotNil(text(of: "a list.txt", in: world.first))
            let next = try world.backup.back(up: world.first, bookID: bookID, source: opened)
            let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false, source: Name.book)
            XCTAssertEqual(outcome.contentPath, Name.book)
            XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.")
        }
    }

    /// Two files of a book from an iPhone differ only in the capitals of their names, and this volume can hold only one of
    /// them. The other stays in the book: it isn't written over the first, and no version made here deletes it (B176).
    func testAFileWhoseNameDiffersOnlyInCapitalsStaysInTheBook() async throws {
        let world = try await makeWorld()
        let volume = try world.second.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        try XCTSkipIf(volume.volumeSupportsCaseSensitiveNames == true, "this volume holds both files")
        let twin = "BOOK.txt", twinText = "Another chapter, in a file of its own."
        // The first device's next version has both, as only a volume that tells capitals apart can.
        try write(twinText, as: "other.txt", in: world.first)
        var manifest = try world.backup.back(up: world.first, bookID: bookID, source: Name.book).manifest
        let index = try XCTUnwrap(manifest.files.firstIndex { $0.path == "other.txt" })
        manifest.files[index].path = twin
        let data = try SyncFormats.encode(manifest), name = StoreBackup.manifestName(for: data)
        try world.drive.write(data, to: world.backup.folder.bookFolder(bookID).appendingPathComponent(name), replacing: false)

        // A device that has the book, and one that downloads it whole.
        let outcome = try await world.fetch.update(package: world.second, to: name, takesDerivedText: false, source: Name.book)
        XCTAssertFalse(outcome.keptBothFiles)
        let third = world.second.deletingLastPathComponent().appendingPathComponent("Third.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: third, withIntermediateDirectories: true)
        try write("{\"title\":\"Third\"}", as: Name.record, in: third)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: name, manifest: manifest), in: third)
        let opened = try await world.fetch.fetch(package: third)
        XCTAssertEqual(opened, Name.book)
        for package in [world.second, third] {
            XCTAssertEqual(text(of: Name.book, in: package), "The book, as it was first imported.")
            XCTAssertEqual(try keptFileNames(in: package), [])
            XCTAssertFalse(StoreFetch.isMissingFiles(package))
            XCTAssertEqual(StoreFetch.pointer(in: package)?.unheld?.map(\.path), [twin])
            XCTAssertFalse(hasChange(package, world, recorded: name, held: name), "nothing was deleted here")
        }

        // A change made here goes up beside it.
        try write("The book, second edition.", as: Name.book, in: world.second)
        let next = try world.secondBackup.back(up: world.second, bookID: bookID, source: Name.book)
        XCTAssertEqual(next.manifest.files.first { $0.path == twin }, manifest.files[index])
        XCTAssertNotEqual(next.manifest.files.first { $0.path == Name.book }?.sha256, manifest.files.first { $0.path == Name.book }?.sha256)
        XCTAssertEqual(next.manifest.opens, Name.book)
        try world.secondBackup.markUploaded(package: world.second, bookID: bookID, result: next)
        XCTAssertEqual(StoreFetch.pointer(in: world.second)?.unheld?.map(\.path), [twin])
        XCTAssertFalse(hasChange(world.second, world, recorded: next.manifestName, held: next.manifestName))

        // Replace Existing takes the whole old book away, that file with it.
        let new = world.second.deletingLastPathComponent().appendingPathComponent("New.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try write("Another book altogether.", as: Name.book, in: new)
        try write("{\"title\":\"Second\"}", as: Name.record, in: new)
        try handOn(StoreFetch.pointer(in: world.second), to: new)
        let replaced = try world.secondBackup.back(up: new, bookID: bookID, source: Name.book)
        XCTAssertEqual(replaced.manifest.files.filter(\.isBookFile).map(\.path), [Name.book])

        // The other device deletes the file: then it is nowhere.
        var without = manifest
        without.files.remove(at: index)
        without.madeFrom = [name, StoreManifest.beginning]
        let last = try SyncFormats.encode(without), lastName = StoreBackup.manifestName(for: last)
        try world.drive.write(last, to: world.backup.folder.bookFolder(bookID).appendingPathComponent(lastName), replacing: false)
        _ = try await world.fetch.update(package: third, to: lastName, takesDerivedText: false, source: Name.book)
        XCTAssertNil(StoreFetch.pointer(in: third)?.unheld)
    }

    /// The library joins another sync folder. The file that this volume can't hold is only in the former one, so no version
    /// made in the new folder lists it: no other device could ever have taken that version (B176).
    func testAFileThisVolumeCannotHoldStaysOutOfAnotherStore() async throws {
        let world = try await makeWorld()
        let digest = String(repeating: "a", count: 64)
        let twin = StoreManifest.File(path: "BOOK.txt", sha256: digest, blob: "\(digest).txt", role: "content", size: 9)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        pointer.unheld = [twin]
        try StoreFetch.write(pointer, in: world.second)
        let folder = SyncFolder(root: world.drive.root.appendingPathComponent("Another", isDirectory: true), access: world.drive)
        let another = StoreBackup(folder: folder, storeID: UUID(), staging: world.secondBackup.staging)
        for edition in ["The first copy there.", "The next version."] {
            try write(edition, as: Name.book, in: world.second)
            let copy = try another.back(up: world.second, bookID: bookID, source: Name.book)
            XCTAssertEqual(copy.manifest.files.filter(\.isBookFile).map(\.path), [Name.book])
            try another.markUploaded(package: world.second, bookID: bookID, result: copy)
        }
    }

    /// TextMouth is stopped once another device's file is in place, before the pointer says so. The next version is taken
    /// all the same: the file that came is no change made here. It used to pass for one, and that older edition went into
    /// use on every device, with the newest kept as a copy on one of them (B236). A person's own change is still kept.
    func testAFileThatCameInBeforeAStopIsNoChangeMadeHere() async throws {
        let edited = "What the listener made of it."
        for bytes in ["The book, second edition.", edited] {
            let world = try await makeWorld()
            let next = try nextVersion(world) { try self.write("The book, second edition.", as: Name.book, in: $0) }
            var stopped = try XCTUnwrap(StoreFetch.pointer(in: world.second))
            let coming = try XCTUnwrap(next.manifest.files.first { $0.path == Name.book })
            stopped.arriving = StorePointer.Arrival(files: [coming.pointerEntry(here: true)], keptBothFiles: nil)
            try StoreFetch.write(stopped, in: world.second)
            try write(bytes, as: Name.book, in: world.second)

            let newest = "The book, third edition, with a new chapter."
            let third = try nextVersion(world) { try self.write(newest, as: Name.book, in: $0) }
            let outcome = try await world.fetch.update(package: world.second, to: third.manifestName, takesDerivedText: false)
            XCTAssertEqual(outcome.keptBothFiles, bytes == edited)
            XCTAssertEqual(text(of: Name.book, in: world.second), bytes == edited ? edited : newest)
            XCTAssertEqual(try keptFileNames(in: world.second).count, bytes == edited ? 1 : 0)
            XCTAssertNil(StoreFetch.pointer(in: world.second)?.arriving, "the update ended")
        }
    }

    #if DEBUG
    /// An update brings the book's file under a new name, and is stopped while the old one is here, or just gone. Then the
    /// listener changes the book. It used to go on with both files on every device, of which only one opens. Now the other
    /// device's becomes a kept copy, as though the update had never begun (B350).
    func testAChangeAfterAStoppedUpdateLeavesOneBook() async throws {
        let theirs = "The book, second edition.", ours = "What the listener made of it.", came = "edition.txt"
        /// Puts the listener's file in the place of the one from before the update, called `name`.
        func replace(in package: URL, as name: String) throws -> (URL, String) {
            try write(ours, as: name, in: package)
            try deleteInTextMouth([Name.book], replacedBy: name, in: package)
            return (package, name)
        }
        // What the listener does with the package that the stop left: where the book is then, and what its file is called.
        let changes: [(told: String, stop: StoreFetch.Step, change: (URL, StoreFetch) async throws -> (URL, String))] = [
            ("edited", .lookedAt, { package, _ in
                try self.write(ours, as: Name.book, in: package)
                return (package, Name.book)
            }),
            ("converted", .lookedAt, { package, _ in try replace(in: package, as: "mine.txt") }),
            ("converted to the very name that came", .lookedAt, { package, _ in try replace(in: package, as: came) }),
            ("downloaded again and edited", .setAside, { package, fetch in
                XCTAssertNil(self.text(of: Name.book, in: package))
                try await fetch.fetch(package: package)
                try self.write(ours, as: Name.book, in: package)
                return (package, Name.book)
            }),
            ("replaced", .lookedAt, { package, _ in
                let new = package.deletingLastPathComponent().appendingPathComponent("New.tmb", isDirectory: true)
                try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
                try self.write(ours, as: "mine.txt", in: new)
                try self.write("{}", as: Name.record, in: new)
                try handOn(StoreFetch.pointer(in: package), to: new)
                return (new, "mine.txt")
            })
        ]
        for (told, stop, change) in changes {
            let world = try await makeWorld()
            let next = try nextVersion(world) { package in
                try FileManager.default.removeItem(at: package.appendingPathComponent(Name.book))
                try self.write(theirs, as: came, in: package)
            }
            // A stop does nothing more, so the update goes on with a copy of the package as that moment left it.
            let whole = world.second, stopped = whole.deletingLastPathComponent().appendingPathComponent("Stopped.tmb")
            var fetch = world.fetch
            fetch.atStep = { step, place in
                if step == stop, place.lastPathComponent == Name.book { try? FileManager.default.copyItem(at: whole, to: stopped) }
            }
            _ = try await fetch.update(package: whole, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(text(of: came, in: stopped), theirs, told)
            let (package, name) = try await change(stopped, world.fetch)

            let outcome = try await world.fetch.update(package: package, to: next.manifestName, takesDerivedText: false, source: name)
            XCTAssertTrue(outcome.keptBothFiles && outcome.usesOwnFile, told)
            XCTAssertEqual(outcome.contentPath, name, told)
            XCTAssertEqual(text(of: name, in: package), ours, told)
            XCTAssertEqual(try keptFiles(in: package), [theirs], told)
            let copy = try world.secondBackup.back(up: package, bookID: bookID, source: name)
            XCTAssertEqual(copy.manifest.files.filter(\.isBookFile).map(\.path), [name], told)
        }
    }
    #endif

    /// Two devices changed the book, and the update that kept both files was stopped before the listener was told. The
    /// update that ends it tells of it (B236).
    func testWhatAStoppedUpdateKeptIsToldOfOnceItEnds() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("The book, second edition.", as: Name.book, in: $0) }
        var stopped = try XCTUnwrap(StoreFetch.pointer(in: world.second))
        stopped.arriving = StorePointer.Arrival(files: [], keptBothFiles: true)
        try StoreFetch.write(stopped, in: world.second)
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(outcome.keptBothFiles)
        XCTAssertNil(StoreFetch.pointer(in: world.second)?.arriving)

        // Stop after the final pointer, before the caller has had a chance to tell the listener (FU109).
        try StoreFetch.reportedKeptFiles(in: world.second, bookID: bookID, storeID: world.storeID, manifest: world.manifest)
        let resumed = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(resumed.keptBothFiles)
        XCTAssertEqual(resumed.usesOwnFile, outcome.usesOwnFile)
        try StoreFetch.reportedKeptFiles(in: world.second, bookID: bookID, storeID: world.storeID, manifest: next.manifestName)
        let again = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertFalse(again.keptBothFiles)
    }

    // Only a Debug build tells a test of these moments (`StoreFetch.atStep`).
    #if DEBUG
    /// TextMouth is stopped once new picture descriptions are in place, or the old ones gone. That is no change to the update
    /// that goes on from there, which has the text read again all the same: the book used to go on without them (FU109). The
    /// version after it doesn't.
    func testAStopAmongTheFilesOfATextLeavesItToBeReadAgain() async throws {
        let words = "{\"pictures\":2,\"described\":\"a harbour at dusk\"}"
        for isDropped in [false, true] {
            // Before the pointer follows the first file, and after.
            for (stop, name) in [(StoreFetch.Step.setAside, Name.descriptions), (.lookedAt, Name.transcript)] {
                let world = try await makeWorld(), whole = world.second
                let before = try nextVersion(world) { try self.write("{}", as: Name.transcript, in: $0) }
                _ = try await world.fetch.update(package: whole, to: before.manifestName, takesDerivedText: false)
                let next = try nextVersion(world) { package in
                    try FileManager.default.removeItem(at: package.appendingPathComponent(Name.transcript))
                    try FileManager.default.removeItem(at: package.appendingPathComponent(Name.descriptions))
                    if !isDropped { try self.write(words, as: Name.descriptions, in: package) }
                }
                // A stop does nothing more, so the update goes on with a copy of the package as that moment left it.
                let stopped = whole.deletingLastPathComponent().appendingPathComponent("Stopped.tmb")
                var fetch = world.fetch
                fetch.atStep = { step, place in
                    if step == stop, place.lastPathComponent == name { try? FileManager.default.copyItem(at: whole, to: stopped) }
                }
                _ = try await fetch.update(package: whole, to: next.manifestName, takesDerivedText: false)
                XCTAssertEqual(StoreFetch.pointer(in: stopped)?.manifest, before.manifestName, name)
                XCTAssertEqual(text(of: Name.descriptions, in: stopped), isDropped ? nil : words, name)

                let outcome = try await world.fetch.update(package: stopped, to: next.manifestName, takesDerivedText: false)
                XCTAssertTrue(outcome.readsTextAgain(ofAudiobook: false), "\(name), dropped: \(isDropped)")
                XCTAssertEqual(text(of: Name.descriptions, in: stopped), isDropped ? nil : words, name)
                let last = try nextVersion(world) { try self.write("{\"more\":1}", as: Name.transcript, in: $0) }
                let later = try await world.fetch.update(package: stopped, to: last.manifestName, takesDerivedText: false)
                XCTAssertFalse(later.readsTextAgain(ofAudiobook: false), name)
            }
        }
    }
    #endif

    /// TextMouth is stopped between the record of a version made here and the pointer that names it, and the book is
    /// changed again. The version is this device's own, so nothing was changed on two devices: that was said, and the
    /// file before was kept as a copy (B236).
    func testAVersionRecordedBeforeAStopIsNoOtherDevices() async throws {
        let world = try await makeWorld()
        let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
        try write("The book, second edition.", as: Name.book, in: world.first)
        let recorded = try world.backup.back(up: world.first, bookID: bookID)
        try StoreFetch.noteRecording(recorded.manifestName, in: world.first)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, world.manifest)
        let newest = "The book, third edition, with a new chapter."
        try write(newest, as: Name.book, in: world.first)

        let outcome = try await own.update(package: world.first, to: recorded.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome, StoreUpdateOutcome())
        XCTAssertEqual(try keptFileNames(in: world.first), [])
        XCTAssertEqual(text(of: Name.book, in: world.first), newest)
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.first))
        XCTAssertEqual(pointer.manifest, recorded.manifestName)
        XCTAssertNil(pointer.recording)
        XCTAssertTrue(hasChange(world.first, world, recorded: recorded.manifestName, held: recorded.manifestName), "the third edition goes up")
        XCTAssertEqual(try world.backup.back(up: world.first, bookID: bookID).manifest.madeFrom?.first, recorded.manifestName)
    }

    /// The same stop, but another device has taken that version already and made its own from it. Its file is taken, as any
    /// next version's is. One it made without that version says nothing of it, and what is here is kept, as before (B236).
    func testAVersionMadeFromOneRecordedBeforeAStopIsTaken() async throws {
        for tookIt in [true, false] {
            let world = try await makeWorld()
            let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
            try write("The book, second edition.", as: Name.book, in: world.first)
            let recorded = try world.backup.back(up: world.first, bookID: bookID)
            try StoreFetch.noteRecording(recorded.manifestName, in: world.first)
            if tookIt { _ = try await world.fetch.update(package: world.second, to: recorded.manifestName, takesDerivedText: false) }
            let newest = "The book, third edition, made on the second device."
            try write(newest, as: Name.book, in: world.second)
            let next = try world.secondBackup.back(up: world.second, bookID: bookID)

            let outcome = try await own.update(package: world.first, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(outcome.keptBothFiles, !tookIt)
            XCTAssertEqual(text(of: Name.book, in: world.first), tookIt ? newest : "The book, second edition.")
            XCTAssertEqual(try keptFileNames(in: world.first).count, tookIt ? 0 : 1)
            XCTAssertNil(StoreFetch.pointer(in: world.first)?.recording)
        }
    }

    /// After the same stop the book's file is deleted in Finder and downloaded again before the next sync. The download
    /// brings the version that the pointer names, the one before. It isn't taken for the recorded version changed again,
    /// which would send the older file to every device: the recorded version's file comes back (B236).
    func testADownloadAfterAStopIsNotTakenForTheRecordedVersion() async throws {
        let world = try await makeWorld()
        let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
        let newest = "The book, second edition."
        try write(newest, as: Name.book, in: world.first)
        let recorded = try world.backup.back(up: world.first, bookID: bookID)
        try StoreFetch.noteRecording(recorded.manifestName, in: world.first)
        try FileManager.default.removeItem(at: world.first.appendingPathComponent(Name.book))
        try await own.fetch(package: world.first)
        XCTAssertEqual(text(of: Name.book, in: world.first), "The book, as it was first imported.")

        _ = try await own.update(package: world.first, to: recorded.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: Name.book, in: world.first), newest)
        XCTAssertFalse(hasChange(world.first, world, recorded: recorded.manifestName, held: recorded.manifestName))
    }

    /// Replace Existing after such a stop: the file that it replaced doesn't come back beside the new one (B236).
    func testAReplacementAfterAStopStays() async throws {
        let world = try await makeWorld()
        let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
        try write("The book, second edition.", as: "second.txt", in: world.first)
        try deleteInTextMouth([Name.book], replacedBy: "second.txt", in: world.first)
        let recorded = try world.backup.back(up: world.first, bookID: bookID)
        try StoreFetch.noteRecording(recorded.manifestName, in: world.first)

        let new = world.first.deletingLastPathComponent().appendingPathComponent("New.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: new, withIntermediateDirectories: true)
        try write("Another book altogether.", as: "third.txt", in: new)
        try write("{\"title\":\"First\"}", as: Name.record, in: new)
        try handOn(StoreFetch.pointer(in: world.first), to: new)

        let outcome = try await own.update(package: new, to: recorded.manifestName, takesDerivedText: false, source: "third.txt")
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertNil(text(of: "second.txt", in: new), "the replaced file came back")
        XCTAssertFalse(StoreFetch.isMissingFiles(new))
        let next = try world.backup.back(up: new, bookID: bookID, source: "third.txt")
        XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.path), ["third.txt"])
        XCTAssertEqual(next.manifest.madeFrom?.first, recorded.manifestName)
    }

    /// After such a stop the book's file is replaced, as an audio edit or a conversion does it, and TextMouth is quit before
    /// the next sync. The replaced file stays replaced, whether only the recorded version has it or the one before too. It
    /// counted as lost: a download brought it back, and it opened, with the new one beside it that nothing showed. Where
    /// another device went on from the recorded version meanwhile, its file is kept beside this one (B236).
    func testAFileReplacedAfterAStopStaysReplaced() async throws {
        for (isNew, wentOn) in [(true, false), (true, true), (false, false), (false, true)] {
            let world = try await makeWorld(), told = "new: \(isNew), went on: \(wentOn)"
            let own = StoreFetch(folder: world.fetch.folder, storeID: world.storeID, staging: world.backup.staging)
            let before = isNew ? "second.txt" : Name.book
            if isNew {
                try write("The book, second edition.", as: before, in: world.first)
                try deleteInTextMouth([Name.book], replacedBy: before, in: world.first)
            } else {
                try write("{\"pictures\":2}", as: Name.descriptions, in: world.first)
            }
            let recorded = try world.backup.back(up: world.first, bookID: bookID, source: before)
            try StoreFetch.noteRecording(recorded.manifestName, in: world.first)
            // It was replaced twice, and the first new file went with the second.
            for name in ["third.txt", "fourth.txt"] {
                try write("The book, as \(name).", as: name, in: world.first)
                try deleteInTextMouth([name == "third.txt" ? before : "third.txt"], replacedBy: name, in: world.first)
            }
            // What TextMouth has in memory of a package goes by its path, so this one is as after a new start.
            let package = world.first.deletingLastPathComponent().appendingPathComponent("Started.tmb", isDirectory: true)
            try FileManager.default.moveItem(at: world.first, to: package)

            var newest = recorded.manifestName
            if wentOn {
                _ = try await world.fetch.update(package: world.second, to: newest, takesDerivedText: false)
                try write("The book, from the second device.", as: before, in: world.second)
                newest = try world.secondBackup.back(up: world.second, bookID: bookID, source: before).manifestName
            }
            let outcome = try await own.update(package: package, to: newest, takesDerivedText: false, source: "fourth.txt")
            XCTAssertEqual(outcome.keptBothFiles, wentOn, told)
            XCTAssertEqual(outcome.usesOwnFile, wentOn, told)
            XCTAssertFalse(outcome.changedContent, told)
            XCTAssertEqual(try keptFiles(in: package), wentOn ? ["The book, from the second device."] : [], told)
            XCTAssertFalse(StoreFetch.isMissingFiles(package), "\(told): a download would bring the replaced file back")
            let next = try world.backup.back(up: package, bookID: bookID, source: "fourth.txt")
            XCTAssertEqual(next.manifest.files.filter { $0.role == "content" && !PackageFileNames.isKeptCopy($0.path) }.map(\.path), ["fourth.txt"], told)
            XCTAssertEqual(next.manifest.madeFrom?.first, newest, told)
        }
    }

    /// Replace Existing, and a reload, put a new package in a book's place: the old package's pointer goes
    /// with it, so the new copy is found changed and uploaded, and never reads as a book with files away.
    func testAReplacedPackageCarriesThePointerAndIsUploaded() async throws {
        let world = try await makeWorld()
        let sandbox = try makeSandboxDirectory("store-update-replaced")
        // The new copy: another file under another name, its own record and text, and no descriptions.
        let replacement = sandbox.appendingPathComponent("Replacement.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        try write("The page, loaded again from its address.", as: "page.html", in: replacement)
        try write("{\"title\":\"First\"}", as: Name.record, in: replacement)
        try write("The reading of the reloaded page.", as: Name.text, in: replacement)
        XCTAssertFalse(hasChange(replacement, world), "without a pointer the copy would never travel")
        try handOn(StoreFetch.pointer(in: world.first), to: replacement)
        XCTAssertFalse(StoreFetch.isMissingFiles(replacement))
        XCTAssertTrue(hasChange(replacement, world))
        let next = try world.backup.back(up: replacement, bookID: bookID)
        XCTAssertNotEqual(next.manifestName, world.manifest)
        XCTAssertEqual(next.manifest.files.map(\.path), [Name.record, Name.text, "page.html"])

        // The other device takes it: the new file comes, and the old file and the descriptions go.
        let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(outcome.changedPaths, [Name.book, Name.descriptions, "page.html"])
        XCTAssertEqual(outcome.contentPath, "page.html")
        XCTAssertEqual(text(of: "page.html", in: world.second), "The page, loaded again from its address.")
        XCTAssertNil(text(of: Name.book, in: world.second))

        // A placeholder's pointer hands on no file that is away, and the new package is whole.
        let other = sandbox.appendingPathComponent("Other.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try write("Another copy.", as: Name.book, in: other)
        let placeholder = sandbox.appendingPathComponent("Placeholder.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: placeholder, withIntermediateDirectories: true)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: world.manifest, manifest: next.manifest), in: placeholder)
        try handOn(StoreFetch.pointer(in: placeholder), to: other)
        XCTAssertFalse(StoreFetch.isMissingFiles(other))
        XCTAssertTrue(hasChange(other, world))
        // A package with no pointer hands nothing on.
        let untracked = sandbox.appendingPathComponent("Untracked.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: untracked, withIntermediateDirectories: true)
        try StoreFetch.carryPointer(StoreFetch.pointer(in: untracked), to: other.appendingPathComponent("nowhere", isDirectory: true))
        XCTAssertNil(StoreFetch.pointer(in: untracked))
    }

    /// Replace Existing with sync off, on a book that this device never downloaded, or of which it lacks the transcript that
    /// another device made. The new copy goes up as the book's next version. The transcript stays with it on the other
    /// device, where the replacement would have deleted it, and comes here with the next download (B255).
    func testACopyThatReplacedABookNotHereGoesUpAndTakesNothingFromIt() async throws {
        for (isKnown, isReplacedTwice) in [(true, false), (false, false), (true, true), (false, true)] {
            let world = try await makeWorld(), edition = "edition.txt", words = "{\"segments\":[\"a harbour\"]}"
            let prior = try nextVersion(world) { package in try self.write(words, as: Name.transcript, in: package) }
            _ = try await world.fetch.update(package: world.second, to: prior.manifestName, takesDerivedText: false)

            // A third device has the book as a placeholder, whose pointer lists no file until a download has begun.
            var pointer = StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: prior.manifestName, manifest: prior.manifest)
            if !isKnown {
                pointer.files = []
                pointer.madeFrom = nil
            }
            var new = try makeSandboxDirectory("replace-unseen")
            try write("{\"title\":\"Third\"}", as: Name.record, in: new)
            try write("Another edition.", as: edition, in: new)
            try handOn(pointer, to: new)
            if isReplacedTwice {
                let last = try makeSandboxDirectory("replace-unseen-again")
                for name in [Name.record, edition] {
                    try FileManager.default.copyItem(at: new.appendingPathComponent(name), to: last.appendingPathComponent(name))
                }
                try handOn(StoreFetch.pointer(in: new), to: last)
                new = last
            }
            let stored = try XCTUnwrap(StoreFetch.storedPointer(in: new))
            XCTAssertGreaterThan(stored.formatVersion, SyncFormats.currentVersion, "an older TextMouth would delete the transcript")
            XCTAssertFalse(StoreFetch.isMissingFiles(new), "it opens without a download")
            XCTAssertEqual(look(new, world, recorded: prior.manifestName, held: prior.manifestName, source: edition), .changed)

            let staging = try makeSandboxDirectory("staging-third")
            let fetch = StoreFetch(folder: world.backup.folder, storeID: world.storeID, staging: staging)
            let backup = StoreBackup(folder: world.backup.folder, storeID: world.storeID, staging: staging)
            // Offline, a book it knows nothing of waits, and stays as it is.
            if !isKnown {
                world.drive.setOffline(true)
                world.drive.setNotDownloaded(prior.manifestName)
                do {
                    try await fetch.restoreRemnants(in: new, mayFetch: { _ in true }, mayReplace: { true })
                    XCTFail("it can't know what else the book has")
                } catch { XCTAssertTrue(error is StoreFetch.UpdateDeferred) }
                world.drive.setOffline(false)
                world.drive.setNotDownloaded(prior.manifestName, false)
                XCTAssertEqual(StoreFetch.storedPointer(in: new), stored)
            }
            try await fetch.restoreRemnants(in: new, mayFetch: { _ in true }, mayReplace: { true })
            let next = try backup.back(up: new, bookID: bookID, source: edition)
            try backup.markUploaded(package: new, bookID: bookID, result: next)

            let outcome = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(outcome.contentPath, edition)
            XCTAssertFalse(outcome.keptBothFiles, "it was replaced on purpose")
            XCTAssertEqual(text(of: edition, in: world.second), "Another edition.")
            XCTAssertNil(text(of: Name.book, in: world.second))
            XCTAssertEqual(text(of: Name.transcript, in: world.second), words)

            XCTAssertTrue(StoreFetch.isMissingFiles(new))
            try await fetch.fetch(package: new)
            XCTAssertEqual(text(of: Name.transcript, in: new), words)
            XCTAssertNil(text(of: Name.book, in: new))
            XCTAssertEqual(text(of: edition, in: new), "Another edition.")
            XCTAssertEqual(StoreFetch.storedPointer(in: new)?.formatVersion, SyncFormats.currentVersion)
            XCTAssertEqual(look(new, world, recorded: next.manifestName, held: next.manifestName, source: edition), .unchanged)
        }
    }

    /// Before such a copy goes up, another device's version comes in: its transcript is newer, and its file is the one that
    /// was replaced. The new copy stays the book here, and brings that transcript with it (B255).
    func testAnotherDevicesVersionMeetsACopyThatReplacedABookNotHere() async throws {
        for isKnown in [true, false] {
            let world = try await makeWorld(), edition = "edition.txt"
            var pointer = StoreFetch.placeholderPointer(
                storeID: world.storeID, manifestName: world.manifest, manifest: try await world.fetch.storedManifest(named: world.manifest, of: bookID)
            )
            if !isKnown {
                pointer.files = []
                pointer.madeFrom = nil
            }
            let new = try makeSandboxDirectory("replace-unseen")
            try write("{\"title\":\"Third\"}", as: Name.record, in: new)
            try write("Another edition.", as: edition, in: new)
            try handOn(pointer, to: new)
            let newer = try nextVersion(world) { package in try self.write("{\"segments\":[]}", as: Name.transcript, in: package) }

            let staging = try makeSandboxDirectory("staging-third")
            let fetch = StoreFetch(folder: world.backup.folder, storeID: world.storeID, staging: staging)
            _ = try await fetch.update(package: new, to: newer.manifestName, takesDerivedText: false, source: edition)
            XCTAssertEqual(text(of: edition, in: new), "Another edition.")
            XCTAssertNil(text(of: Name.book, in: new), "the replaced file came back")
            XCTAssertEqual(text(of: Name.transcript, in: new), "{\"segments\":[]}")
            let backup = StoreBackup(folder: world.backup.folder, storeID: world.storeID, staging: staging)
            let next = try backup.back(up: new, bookID: bookID, source: edition)
            XCTAssertEqual(
                Set(next.manifest.files.filter(\.travels).map(\.path)), [edition, Name.transcript, Name.descriptions]
            )
        }
    }

    /// A partial download has just the first file of two. The replacement
    /// also has just that file, with new bytes at the same size and date.
    /// Both the change and the omission must travel (FU76).
    func testReplacingAPartialDownloadRechecksTheContentThatWasHere() async throws {
        let world = try await makeWorld()
        let manager = FileManager.default
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let second = "second.txt"
        let prior = try nextVersion(world) { package in
            try self.write("four", as: Name.book, in: package)
            try self.write("Second part.", as: second, in: package)
            try manager.setAttributes([.modificationDate: date], ofItemAtPath: package.appendingPathComponent(Name.book).path)
        }
        _ = try await world.fetch.update(package: world.second, to: prior.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: second, in: world.second), "Second part.")

        // The first device has downloaded everything except the second part.
        var partial = try XCTUnwrap(StoreFetch.pointer(in: world.first))
        let index = try XCTUnwrap(partial.files.firstIndex { $0.path == second })
        partial.files[index].onThisDevice = false
        try StoreFetch.write(partial, in: world.first)
        try manager.removeItem(at: world.first.appendingPathComponent(second))
        let replacement = try makeSandboxDirectory("replace-partial")
        try write("five", as: Name.book, in: replacement)
        let file = replacement.appendingPathComponent(Name.book)
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let known = try XCTUnwrap(partial.files.first { $0.path == Name.book })
        XCTAssertTrue(StoreBackup.isAsRecorded(file, by: known))
        for name in [Name.record, Name.descriptions] {
            try manager.copyItem(at: world.first.appendingPathComponent(name), to: replacement.appendingPathComponent(name))
        }

        try handOn(partial, to: replacement)
        XCTAssertTrue(hasChange(replacement, world, recorded: prior.manifestName, held: prior.manifestName))
        let next = try world.backup.back(up: replacement, bookID: bookID)
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: Name.book, in: world.second), "five")
        XCTAssertNil(text(of: second, in: world.second))
    }

    /// After Remove Download the book's own file is away, and the new copy
    /// that replaced it has its file under another name. The other device's
    /// version, recorded before the new copy's backup, is taken first, as the
    /// backup's scan does it; the old file must not become the book again,
    /// as an entry away would make it, and the two changes go up together
    /// (FU76). Unless the other device changed the book's file as well,
    /// neither keeps the old one as a copy and speaks of two, whatever an
    /// earlier TextMouth called it (FU80). If it did, both keep its words.
    func testAReplacedRemovedDownloadStaysTheBookThroughAnotherDevicesVersion() async throws {
        let reserved = "content.md.edited-notes.txt", edited = "The book, with a page more."
        for (old, isEditedThere) in [(Name.book, false), (reserved, false), (Name.book, true), (reserved, true)] {
            let round = "\(old), edited on the other device: \(isEditedThere)"
            let world = try await makeWorld(source: old)
            let manager = FileManager.default
            // The first device removes its download: the pointer marks the book's file away, and the file goes.
            var removed = try XCTUnwrap(StoreFetch.pointer(in: world.first))
            let index = try XCTUnwrap(removed.files.firstIndex { $0.path == old })
            removed.files[index].onThisDevice = false
            try StoreFetch.write(removed, in: world.first)
            try manager.removeItem(at: world.first.appendingPathComponent(old))

            // The second device describes the pictures again, and its version is recorded first.
            let described = "{\"pictures\":2,\"described\":\"a ferry at noon\"}"
            try write(described, as: Name.descriptions, in: world.second)
            if isEditedThere { try write(edited, as: old, in: world.second) }
            let theirs = try world.secondBackup.back(up: world.second, bookID: bookID)
            try world.secondBackup.markUploaded(package: world.second, bookID: bookID, result: theirs)
            XCTAssertNotEqual(theirs.manifestName, world.manifest)

            // The first device's new copy: its file under another name, and its own record.
            let sandbox = try makeSandboxDirectory("store-update-replaced-removed")
            let replacement = sandbox.appendingPathComponent("Replacement.tmb", isDirectory: true)
            try manager.createDirectory(at: replacement, withIntermediateDirectories: true)
            let page = "The page, loaded again from its address."
            try write(page, as: "page.html", in: replacement)
            try write("{\"title\":\"First\"}", as: Name.record, in: replacement)
            try handOn(StoreFetch.pointer(in: world.first), to: replacement)

            // The first device takes the second's version before its own backup.
            let fetch = StoreFetch(folder: world.backup.folder, storeID: world.storeID, staging: sandbox.appendingPathComponent("Staging"))
            let outcome = try await fetch.update(package: replacement, to: theirs.manifestName, takesDerivedText: false)
            XCTAssertFalse(outcome.changedContent, "the row would name the old file again")
            XCTAssertEqual(outcome.keptBothFiles, isEditedThere, round)
            XCTAssertEqual(try keptFiles(in: replacement), isEditedThere ? [edited] : [], round)
            XCTAssertFalse(StoreFetch.isMissingFiles(replacement), "the new copy is whole, never In Cloud")
            XCTAssertEqual(text(of: "page.html", in: replacement), page)
            XCTAssertEqual(text(of: Name.descriptions, in: replacement), described)

            // Its backup then sends the new copy with the second device's descriptions as the next version.
            XCTAssertTrue(hasChange(replacement, world, recorded: theirs.manifestName, held: theirs.manifestName))
            let next = try world.backup.back(up: replacement, bookID: bookID)
            XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.path), ["page.html"])
            XCTAssertEqual(next.manifest.madeWithout, isEditedThere ? [theirs.manifestName] : nil, round)
            let descriptions = try XCTUnwrap(next.manifest.files.first { $0.path == Name.descriptions })
            XCTAssertEqual(descriptions.sha256, try FileDigest.sha256(of: world.second.appendingPathComponent(Name.descriptions)))
            try world.backup.markUploaded(package: replacement, bookID: bookID, result: next)
            XCTAssertEqual(look(replacement, world, recorded: next.manifestName, held: next.manifestName), .unchanged, round)
            let theirsAfter = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(theirsAfter.contentPath, "page.html")
            XCTAssertEqual(text(of: "page.html", in: world.second), page)
            // A file with a reserved name is deleted for no other device (B135): it stays under that name, a kept copy's.
            let isKeptAsCopy = isEditedThere && old == Name.book
            XCTAssertEqual(theirsAfter.keptBothFiles, isKeptAsCopy, round)
            XCTAssertEqual(try keptFiles(in: world.second), isKeptAsCopy ? [edited] : [], round)
            let theirWords = isEditedThere ? edited : "The book, as it was first imported."
            XCTAssertEqual(text(of: old, in: world.second), old == Name.book ? nil : theirWords, round)
            XCTAssertEqual(look(world.second, world, recorded: next.manifestName, held: next.manifestName), .unchanged, round)
            XCTAssertEqual(text(of: Name.descriptions, in: world.second), described)
        }
    }

    /// Another device's version can come in before a replaced book's first backup. A new file with the old one's name,
    /// size and date is still found after it, and goes up with the other device's change (B142).
    func testAReplacedFileOfTheSameNameSizeAndDateOutlivesAnotherDevicesVersion() async throws {
        let world = try await makeWorld()
        let described = "{\"pictures\":2,\"described\":\"a ferry at noon\"}"
        try write(described, as: Name.descriptions, in: world.second)
        let theirs = try world.secondBackup.back(up: world.second, bookID: bookID)
        try world.secondBackup.markUploaded(package: world.second, bookID: bookID, result: theirs)

        let replacement = try makeSandboxDirectory("store-update-replaced-alike")
        let old = world.first.appendingPathComponent(Name.book), new = replacement.appendingPathComponent(Name.book)
        let edition = String(try XCTUnwrap(text(of: Name.book, in: world.first)).reversed())
        try write(edition, as: Name.book, in: replacement)
        try write("{\"title\":\"First\"}", as: Name.record, in: replacement)
        // The old file's date is changed too, to a whole second, and a backup takes it into the pointer.
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        for file in [old, new] { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path) }
        _ = try world.backup.back(up: world.first, bookID: bookID)
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.first))
        XCTAssertTrue(StoreBackup.isAsRecorded(new, by: try XCTUnwrap(pointer.files.first { $0.path == Name.book })))
        try handOn(pointer, to: replacement)

        let first = StoreFetch(folder: world.backup.folder, storeID: world.storeID, staging: world.backup.staging)
        _ = try await first.update(package: replacement, to: theirs.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: Name.descriptions, in: replacement), described)
        XCTAssertEqual(text(of: Name.book, in: replacement), edition)
        XCTAssertTrue(hasChange(replacement, world, recorded: theirs.manifestName, held: theirs.manifestName))
        let next = try world.backup.back(up: replacement, bookID: bookID)
        _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(text(of: Name.book, in: world.second), edition)
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), described)
    }

    /// A package this store does not track is refused, untouched; so is a manifest that is not its name.
    func testWhatAnUpdateRefuses() async throws {
        let world = try await makeWorld()
        let next = try nextVersion(world) { try self.write("The book, reloaded from its address with a new chapter.", as: Name.book, in: $0) }
        do {
            _ = try await world.fetch.update(package: world.second, to: "0000.manifest.json", takesDerivedText: false)
            XCTFail("no such manifest")
        } catch {}
        try FileManager.default.removeItem(at: world.second.appendingPathComponent(StorePointer.fileName))
        do {
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            XCTFail("no pointer")
        } catch {
            XCTAssertEqual(error as? SyncProblem, .notASyncFolder)
        }
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.")
    }

    // MARK: - The other book of a shared package (B328)

    /// A book that uses the first device's package beside the one of these tests, and its version in the store.
    private typealias Heir = (id: UUID, version: String)

    /// Has another book use the first device's package. The pointer names the book of these tests, which went up last.
    private func addSharingBook(to world: World) throws -> Heir {
        let id = UUID(), version = try world.backup.back(up: world.first, bookID: id).manifestName
        _ = try world.backup.back(up: world.first, bookID: bookID)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.bookID, bookID)
        return (id, version)
    }

    /// Hands the first device's package to `heir`, whose version this device holds.
    private func handOver(to heir: Heir, in world: World, mayFetch: Bool = true) async throws {
        try await world.fetch.handOver(
            world.first, to: heir.id, holding: heir.version, newest: heir.version, mayFetch: { _ in mayFetch }
        )
    }

    /// What the backup's scan finds of the first device's package for `heir`, whose version this device holds.
    private func look(for heir: Heir, in world: World) -> StoreBackupLook {
        StoreBackup.look(at: world.first, bookID: heir.id, storeID: world.storeID, recorded: heir.version, held: heir.version)
    }

    /// The book that the pointer named has left the package, which then becomes the other one's. What differs from that
    /// one's version counts as a change made here, also where it went up as the former book's. Nothing goes from the sync
    /// folder.
    func testThePointerIsHandedToTheBookThatStays() async throws {
        for (isChanged, wentUp) in [(false, false), (true, false), (true, true)] {
            let world = try await makeWorld(), heir = try addSharingBook(to: world)
            XCTAssertEqual(look(for: heir, in: world), .namesAnotherBook(bookID))
            if isChanged { try write("The book, corrected while both used it.", as: Name.book, in: world.first) }
            if wentUp { _ = try nextVersion(world) { _ in } }
            let stored = try FileManager.default.subpathsOfDirectory(atPath: world.drive.root.path)

            try await handOver(to: heir, in: world)
            let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.first))
            XCTAssertEqual(pointer.bookID, heir.id)
            XCTAssertEqual(pointer.manifest, heir.version)
            XCTAssertNil(pointer.madeWithout, "a change made here, over the version that every device has")
            XCTAssertEqual(look(for: heir, in: world), isChanged ? .changed : .unchanged)
            let next = try world.backup.back(up: world.first, bookID: heir.id)
            XCTAssertEqual(next.manifestName != heir.version, isChanged)
            let digest = try FileDigest.sha256(of: world.first.appendingPathComponent(Name.book))
            XCTAssertEqual(next.manifest.files.first { $0.path == Name.book }?.sha256, digest)
            XCTAssertTrue(Set(try FileManager.default.subpathsOfDirectory(atPath: world.drive.root.path)).isSuperset(of: stored))
        }
    }

    /// A file that has gone from the package counts as away for the book that stays, whose other devices have it still, and
    /// a download brings it back. A track whose place an edit took doesn't, since an edit is for every book of the package.
    func testOnlyAReplacedTrackIsGoneForTheBookThatStays() async throws {
        for isTrack in [false, true] {
            let world = try await makeWorld()
            try write("Track 1.", as: "01.mp3", in: world.first)
            let heir = try addSharingBook(to: world)
            // The former book's next version lacks the file.
            _ = try nextVersion(world) { package in
                if isTrack { try self.write("Track 1, shortened.", as: "01.m4a", in: package) }
                try FileManager.default.removeItem(at: package.appendingPathComponent(isTrack ? "01.mp3" : Name.descriptions))
            }
            try await handOver(to: heir, in: world)
            XCTAssertEqual(StoreFetch.isMissingFiles(world.first), !isTrack)
            XCTAssertEqual(look(for: heir, in: world), isTrack ? .changed : .unchanged)
            if isTrack {
                let next = try world.backup.back(up: world.first, bookID: heir.id)
                XCTAssertEqual(next.manifest.files.map(\.path).filter { $0.hasPrefix("01") }, ["01.m4a"])
            } else {
                try await world.fetch.fetch(package: world.first)
                XCTAssertEqual(text(of: Name.descriptions, in: world.first), "{\"pictures\":1}")
            }
        }
    }

    /// Remove Download took the book's file away. The book that stays has the same one in the sync folder, and a download
    /// brings that. One that only the former book had there comes first, by the pointer as it was. Remove Download refused
    /// the book that stays, and doesn't any more.
    func testABookTakesOverAPackageWhoseFileIsAway() async throws {
        let edition = "The book, another edition."
        for isNewer in [false, true] {
            let world = try await makeWorld(), heir = try addSharingBook(to: world)
            if isNewer { _ = try nextVersion(world) { try self.write(edition, as: Name.book, in: $0) } }
            let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.storeID, staging: world.fetch.staging)
            do {
                _ = try await removal.removeDownload(of: world.first, bookID: heir.id, mayDownload: true)
                XCTFail("the pointer names another book")
            } catch { XCTAssertEqual(error as? SyncRemovalRefusal, .notBackedUp) }
            _ = try await removal.removeDownload(of: world.first, bookID: bookID, mayDownload: true)
            world.drive.setArrivesWhenRead(true)

            if isNewer {
                let before = StoreFetch.storedPointer(in: world.first)
                do {
                    try await handOver(to: heir, in: world)
                    XCTFail("nothing could bring that file back")
                } catch is StoreFetch.UpdateDeferred {}
                XCTAssertEqual(StoreFetch.storedPointer(in: world.first), before)
                try await world.fetch.fetch(package: world.first)
            }
            try await handOver(to: heir, in: world)
            XCTAssertEqual(StoreFetch.isMissingFiles(world.first), !isNewer)
            XCTAssertEqual(look(for: heir, in: world), isNewer ? .changed : .unchanged)
            if isNewer {
                XCTAssertEqual(text(of: Name.book, in: world.first), edition)
            } else {
                // It comes from the other book's own folder.
                try FileManager.default.removeItem(at: world.fetch.folder.bookFolder(bookID))
                try await world.fetch.fetch(package: world.first)
                XCTAssertEqual(text(of: Name.book, in: world.first), "The book, as it was first imported.")
                _ = try await removal.removeDownload(of: world.first, bookID: heir.id, mayDownload: true)
                XCTAssertNil(text(of: Name.book, in: world.first))
            }
        }
    }

    /// Another device's package of `heir`, just downloaded.
    private func download(_ heir: Heir, in world: World) async throws -> URL {
        let package = try makeSandboxDirectory("store-update-elsewhere")
        let manifest = try await world.fetch.storedManifest(named: heir.version, of: heir.id)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: world.storeID, manifestName: heir.version, manifest: manifest), in: package)
        try await world.fetch.fetch(package: package)
        return package
    }

    /// Hands the first device's package to `heir`, where this device counts `held` as the version it holds, and brings it to
    /// `newest`, as a sync does.
    private func takeOver(by heir: Heir, holding held: String?, newest: String, in world: World) async throws {
        try await world.fetch.handOver(world.first, to: heir.id, holding: held, newest: newest)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, heir.version, "the version whose files are here")
        _ = try await world.fetch.update(package: world.first, to: newest, takesDerivedText: false)
    }

    /// Another device changed the book that stays twice. After Stop Syncing this one doesn't know which version it holds, or
    /// it noted one as held whose files never came. The files here tell, so the oldest one makes room for the newest and
    /// never goes up over it. A change made here does go up, and each device keeps the other's file beside it.
    func testTheFilesTellWhichVersionThePackageHolds() async throws {
        let ours = "The book, corrected here.", newest = "The book, corrected again elsewhere."
        for (isNoted, isChanged) in [(false, false), (false, true), (true, false), (true, true)] {
            let world = try await makeWorld(), heir = try addSharingBook(to: world), elsewhere = try await download(heir, in: world)
            let versions = try ["The book, corrected elsewhere.", newest].map { edition in
                try nextVersion(of: heir.id, in: elsewhere, by: world.secondBackup) { try self.write(edition, as: Name.book, in: $0) }
                    .manifestName
            }
            if isChanged { try write(ours, as: Name.book, in: world.first) }
            try await takeOver(by: heir, holding: isNoted ? versions[0] : nil, newest: versions[1], in: world)
            XCTAssertEqual(text(of: Name.book, in: world.first), isChanged ? ours : newest)
            XCTAssertEqual(try keptFiles(in: world.first), isChanged ? [newest] : [])
            XCTAssertEqual(look(for: (heir.id, versions[1]), in: world), isChanged ? .changed : .unchanged)
            guard isChanged else { continue }
            let next = try world.backup.back(up: world.first, bookID: heir.id).manifest
            XCTAssertEqual(next.madeWithout?.contains(versions[1]), true, "the other device keeps its own")
        }
    }

    /// Another device edited a track of the book that stays, which has another name since. The older one here is no edit of
    /// that: it goes, and a track that was changed here goes up beside the new one.
    func testATrackEditedElsewhereReplacesTheOlderOneHere() async throws {
        let edited = "Track 1, shortened elsewhere.", ours = "Track 2, shortened here."
        for isChanged in [false, true] {
            let world = try await makeWorld()
            for name in ["01.mp3", "02.mp3"] { try write("Track \(name).", as: name, in: world.first) }
            let heir = try addSharingBook(to: world), elsewhere = try await download(heir, in: world)
            let version = try nextVersion(of: heir.id, in: elsewhere, by: world.secondBackup) { package in
                try self.write(edited, as: "01.m4a", in: package)
                try FileManager.default.removeItem(at: package.appendingPathComponent("01.mp3"))
            }.manifestName
            if isChanged { try write(ours, as: "02.mp3", in: world.first) }
            try await takeOver(by: heir, holding: nil, newest: version, in: world)
            XCTAssertNil(text(of: "01.mp3", in: world.first))
            XCTAssertEqual(text(of: "01.m4a", in: world.first), edited)
            XCTAssertEqual(text(of: "02.mp3", in: world.first), isChanged ? ours : "Track 02.mp3.")
            XCTAssertEqual(look(for: (heir.id, version), in: world), isChanged ? .changed : .unchanged)
        }
    }

    /// Two devices changed the book that stays at the same time, and the version made here lost. The newest doesn't name it,
    /// and the files tell it all the same. So the other device's file is in use, with this one's kept beside it.
    func testAVersionThatLostIsKnownByItsFiles() async throws {
        let ours = "The book, corrected here.", theirs = "The book, corrected elsewhere."
        let world = try await makeWorld(), id = UUID()
        let shared: Heir = (id, try world.backup.back(up: world.first, bookID: id).manifestName)
        let elsewhere = try await download(shared, in: world)
        let heir: Heir = (id, try nextVersion(of: id, in: world.first, by: world.backup) { try self.write(ours, as: Name.book, in: $0) }.manifestName)
        let version = try nextVersion(of: id, in: elsewhere, by: world.secondBackup) { try self.write(theirs, as: Name.book, in: $0) }.manifestName
        // The other book goes up last, so the pointer names that one.
        _ = try world.backup.back(up: world.first, bookID: bookID)

        try await takeOver(by: heir, holding: nil, newest: version, in: world)
        XCTAssertEqual(text(of: Name.book, in: world.first), theirs)
        XCTAssertEqual(try keptFiles(in: world.first), [ours])
        XCTAssertEqual(look(for: (id, version), in: world), .unchanged)
    }

    /// A second device's correction lost to a third one's version, and went up again on top of that. The file corrected here
    /// is as far from all of these. It is no change of the version that lost, or the correction would count as known here,
    /// and nobody would be told of it on this device.
    func testAChangeMadeHereIsNoneOfAVersionThatLost() async throws {
        let ours = "The book, corrected here.", theirs = "The book, corrected elsewhere.", descriptions = "{\"pictures\":12}"
        let world = try await makeWorld(), heir = try addSharingBook(to: world)
        let second = try await download(heir, in: world), third = try await download(heir, in: world)
        _ = try nextVersion(of: heir.id, in: second, by: world.secondBackup) { try self.write(theirs, as: Name.book, in: $0) }
        let winner = try nextVersion(of: heir.id, in: third, by: world.secondBackup) {
            try self.write(descriptions, as: Name.descriptions, in: $0)
        }.manifestName
        _ = try await world.fetch.update(package: second, to: winner, takesDerivedText: false)
        let newest = try nextVersion(of: heir.id, in: second, by: world.secondBackup) { _ in }.manifestName
        try write(ours, as: Name.book, in: world.first)

        try await takeOver(by: heir, holding: nil, newest: newest, in: world)
        XCTAssertEqual(text(of: Name.book, in: world.first), ours)
        XCTAssertEqual(try keptFiles(in: world.first), [theirs])
        XCTAssertEqual(text(of: Name.descriptions, in: world.first), descriptions)
        XCTAssertEqual(look(for: (heir.id, newest), in: world), .changed)
    }

    /// TextMouth was stopped as another device's edition of the former book came into the package, whose pointer says still
    /// that its version was made here. The file goes up as the other book's, and the other devices keep theirs beside it.
    func testAnEditionThatAStopLeftInThePackageIsNoChangeMadeHere() async throws {
        let world = try await makeWorld(), heir = try addSharingBook(to: world)
        var stopped = try XCTUnwrap(StoreFetch.pointer(in: world.first))
        XCTAssertEqual(stopped.madeHere, true)
        stopped.arriving = StorePointer.Arrival(files: [])
        try StoreFetch.write(stopped, in: world.first)
        try write("Another edition of the former book.", as: Name.book, in: world.first)
        try await handOver(to: heir, in: world)
        XCTAssertEqual(try world.backup.back(up: world.first, bookID: heir.id).manifest.madeWithout, [heir.version])
    }

    /// Three books use the package. Another device's edition of the first came into it, the first left, and then the second,
    /// before anything went up as the second's. The second's pointer lists that book's own file, which is the third's too,
    /// and says that the file here wasn't made from it. So it is no change made here for the third either, and the other
    /// devices keep the third's own file beside the edition.
    func testAnEditionHandedOnTwiceIsStillNoChangeMadeHere() async throws {
        let world = try await makeWorld(), third = try addSharingBook(to: world), second = try addSharingBook(to: world)
        let named = try XCTUnwrap(StoreFetch.pointer(in: world.first)).manifest
        let elsewhere = try await download((bookID, named), in: world)
        let edition = try nextVersion(of: bookID, in: elsewhere, by: world.secondBackup) {
            try self.write("Another edition of the former book.", as: Name.book, in: $0)
        }
        _ = try await world.fetch.update(package: world.first, to: edition.manifestName, takesDerivedText: false)

        try await handOver(to: second, in: world)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.madeWithout, [second.version])
        try await handOver(to: third, in: world)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.bookID, third.id)
        XCTAssertEqual(try world.backup.back(up: world.first, bookID: third.id).manifest.madeWithout, [third.version])
        XCTAssertEqual(try keptFiles(in: world.first), ["The book, as it was first imported."])
    }

    /// Another device gave the former book an edition with a shortened track, which came into the package. The book that stays
    /// has had two versions with the same files of its own, and the edition goes up as its next. Each device that holds one
    /// of the two keeps those files beside the edition, the one that was off since the first version too. So does this one,
    /// as all the others may have the book away. It is the same where this device then made the former book's last version,
    /// for its descriptions alone, and where another device has made a newer version of the book that stays.
    func testEveryDeviceKeepsTheFilesThatAnEditionOfTheFormerBookReplaces() async throws {
        let originals = ["The book, as it was first imported.", "Track 1."], edition = "Another edition of the former book."
        /// A change to the descriptions alone.
        func describe(_ pictures: Int) -> (URL) throws -> Void {
            { try self.write("{\"pictures\":\(pictures)}", as: Name.descriptions, in: $0) }
        }
        for (isLastMadeHere, isNewerElsewhere) in [(false, false), (true, false), (false, true)] {
            let world = try await makeWorld(), id = UUID()
            try write(originals[1], as: "01.mp3", in: world.first)
            let old = try await download((id, world.backup.back(up: world.first, bookID: id).manifestName), in: world)
            let heir: Heir = (id, try nextVersion(of: id, in: world.first, by: world.backup, change: describe(2)).manifestName)
            let recent = try await download(heir, in: world)
            // The former book goes up last, so the pointer names it, and another device makes its next version.
            let elsewhere = try await download((bookID, world.backup.back(up: world.first, bookID: bookID).manifestName), in: world)
            let version = try nextVersion(of: bookID, in: elsewhere, by: world.secondBackup) { package in
                try self.write(edition, as: Name.book, in: package)
                try self.write("Track 1, shortened.", as: "01.m4a", in: package)
                try FileManager.default.removeItem(at: package.appendingPathComponent("01.mp3"))
            }
            _ = try await world.fetch.update(package: world.first, to: version.manifestName, takesDerivedText: false)
            if isLastMadeHere { _ = try nextVersion(world, change: describe(3)) }
            var newest = heir.version
            if isNewerElsewhere { newest = try nextVersion(of: id, in: recent, by: world.secondBackup, change: describe(4)).manifestName }

            // While this device may not fetch its copies, the package waits.
            let held = isNewerElsewhere ? nil : newest
            do {
                try await world.fetch.handOver(world.first, to: id, holding: held, newest: newest, mayFetch: { _ in false })
                XCTFail("the files would be in the sync folder alone")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(StoreFetch.pointer(in: world.first)?.bookID, bookID)
            try await world.fetch.handOver(world.first, to: id, holding: held, newest: newest)
            XCTAssertEqual(StoreFetch.pointer(in: world.first)?.manifest, heir.version)
            let here = try await world.fetch.update(package: world.first, to: newest, takesDerivedText: false)
            XCTAssertTrue(here.keptBothFiles)
            XCTAssertTrue(here.usesOwnFile)

            let next = try nextVersion(of: id, in: world.first, by: world.backup) { _ in }.manifestName
            for package in [old, recent] {
                let outcome = try await world.fetch.update(package: package, to: next, takesDerivedText: false)
                XCTAssertTrue(outcome.keptBothFiles)
                XCTAssertFalse(outcome.usesOwnFile)
            }
            for package in [world.first, old, recent] {
                XCTAssertEqual(text(of: Name.book, in: package), edition)
                XCTAssertEqual(text(of: "01.m4a", in: package), "Track 1, shortened.")
                XCTAssertNil(text(of: "01.mp3", in: package))
                XCTAssertEqual(try keptFiles(in: package), originals)
            }
        }
    }

    /// A power cut left half of a file that only the former book's version has. It is whole again before the package is the
    /// other book's, for which half a file would be a change. While its copy may not be fetched, the pointer stays.
    func testAFileCutShortIsWholeBeforeThePointerIsHandedOn() async throws {
        let world = try await makeWorld(), heir = try addSharingBook(to: world)
        let file = world.first.appendingPathComponent(Name.book)
        _ = try nextVersion(world) { try PowerCut.whole.write(to: $0.appendingPathComponent(Name.book)) }
        try PowerCut.cutShort.strike(file)
        do {
            try await handOver(to: heir, in: world, mayFetch: false)
            XCTFail("half a file would go up")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.bookID, bookID)
        try await handOver(to: heir, in: world)
        XCTAssertEqual(try Data(contentsOf: file), PowerCut.whole)
        XCTAssertEqual(StoreFetch.pointer(in: world.first)?.bookID, heir.id)
    }

    /// Replace Existing of a book that shares its package. The new copy takes the package's pointer along, which names the
    /// other book, and the next sync makes it the replaced book's (FU80). So it goes up as that one's next version, an
    /// ordinary one for every device, unless another device changed the book meanwhile: then both files are kept. The
    /// other book's package isn't touched.
    func testACopyThatReplacesOneBookOfASharedPackageGoesUpAsItsNextVersion() async throws {
        let page = "The page, loaded again from its address.", theirs = "The book, corrected elsewhere."
        for isChangedElsewhere in [false, true] {
            let world = try await makeWorld(), heir = try addSharingBook(to: world), elsewhere = try await download(heir, in: world)
            var newest = heir.version
            if isChangedElsewhere {
                newest = try nextVersion(of: heir.id, in: elsewhere, by: world.secondBackup) { try self.write(theirs, as: Name.book, in: $0) }
                    .manifestName
            }
            let former = try XCTUnwrap(StoreFetch.storedPointer(in: world.first)), new = try makeSandboxDirectory("replaced-shared")
            try write(page, as: "page.html", in: new)
            try write("{\"title\":\"First\"}", as: Name.record, in: new)
            try handOn(StoreFetch.pointer(in: world.first), to: new)

            try await world.fetch.handOver(new, to: heir.id, holding: isChangedElsewhere ? nil : newest, newest: newest)
            _ = try await world.fetch.update(package: new, to: newest, takesDerivedText: false)
            XCTAssertFalse(StoreFetch.isMissingFiles(new), "the new copy is whole")
            XCTAssertNil(text(of: Name.book, in: new), "the replaced file came back")
            XCTAssertEqual(try keptFiles(in: new), isChangedElsewhere ? [theirs] : [])
            let next = try world.backup.back(up: new, bookID: heir.id)
            XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.path), ["page.html"])

            let outcome = try await world.fetch.update(package: elsewhere, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(text(of: "page.html", in: elsewhere), page)
            XCTAssertNil(text(of: Name.book, in: elsewhere))
            XCTAssertEqual(outcome.keptBothFiles, isChangedElsewhere)
            XCTAssertEqual(try keptFiles(in: elsewhere), isChangedElsewhere ? [theirs] : [])
            XCTAssertEqual(StoreFetch.storedPointer(in: world.first), former)
            XCTAssertEqual(text(of: Name.book, in: world.first), "The book, as it was first imported.")
        }
    }

    // MARK: - A damaged pointer (FU80)

    /// Leaves the pointer of the package at `package` as a power cut can: empty, or holding only a part.
    private func damagePointer(in package: URL, to rest: String = "") throws {
        try write(rest, as: StorePointer.fileName, in: package)
        XCTAssertNil(StoreFetch.pointer(in: package))
    }

    /// Has the pointer of `package` written anew and brings the package to `newest`, as a sync does.
    private func mend(_ package: URL, to newest: String, in world: World) async throws -> StoreUpdateOutcome {
        XCTAssertEqual(look(package, world, recorded: newest, held: newest), .holdsAnotherVersion, "passed by")
        try await world.fetch.mendPointer(in: package, of: bookID, newest: newest)
        return try await world.fetch.update(package: package, to: newest, takesDerivedText: false)
    }

    /// The backup passed by a book whose pointer is damaged, for good and without a word. Now the files tell which version
    /// they are. An older one makes room for the newest. A file changed here goes up, and since nothing says what that
    /// change was made from, the other device keeps its own beside it, and so does this one where both changed it.
    func testADamagedPointerIsWrittenAnewFromWhatThePackageHolds() async throws {
        let ours = "The book, corrected here.", theirs = "Corrected elsewhere.", first = "The book, as it was first imported."
        for isChangedHere in [false, true] {
            for changedThere in [nil, Name.book, Name.descriptions] {
                let world = try await makeWorld(), told = "\(isChangedHere), \(changedThere ?? "nothing")"
                try damagePointer(in: world.first, to: isChangedHere ? "{\"formatVersion\":1,\"book" : "")
                if isChangedHere { try write(ours, as: Name.book, in: world.first) }
                var newest = world.manifest
                if let changedThere {
                    newest = try nextVersion(of: bookID, in: world.second, by: world.secondBackup) {
                        try self.write(theirs, as: changedThere, in: $0)
                    }.manifestName
                }
                let isBookChangedThere = changedThere == Name.book
                let outcome = try await mend(world.first, to: newest, in: world)
                XCTAssertEqual(outcome.keptBothFiles, isChangedHere && isBookChangedThere, told)
                XCTAssertFalse(StoreFetch.isMissingFiles(world.first), told)
                // What is as the version has it was read for the mending, and isn't read again.
                XCTAssertEqual(look(world.first, world, recorded: newest, held: newest), isChangedHere ? .changed : .unchanged, told)
                XCTAssertEqual(try keptFiles(in: world.first), outcome.keptBothFiles ? [theirs] : [], told)

                let next = try world.backup.back(up: world.first, bookID: bookID)
                XCTAssertEqual(next.manifestName == newest, !isChangedHere, "only a change makes a new version: \(told)")
                _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
                for package in [world.first, world.second] {
                    XCTAssertEqual(text(of: Name.book, in: package), isChangedHere ? ours : isBookChangedThere ? theirs : first, told)
                    XCTAssertEqual(text(of: Name.descriptions, in: package), changedThere == Name.descriptions ? theirs : "{\"pictures\":1}", told)
                }
                XCTAssertEqual(try keptFiles(in: world.second), isChangedHere ? [isBookChangedThere ? theirs : first] : [], told)
            }
        }
    }

    /// The same power cut left nothing of the book's file, or nothing or a part of its descriptions, which had just gone up.
    /// That is no change made here either (B174). The good one comes back, at once or with the next download, and nothing goes
    /// up. Descriptions that end elsewhere than a power cut would end them are a change, and the whole ones stay beside it.
    func testWhatAPowerCutLeftIsNoChangeAfterADamagedPointer() async throws {
        let cuts = PowerCut.toNothing.map { (Name.book, $0.left, false) } + PowerCut.allCases.map { (Name.descriptions, $0.left, false) }
        for (name, left, isChange) in cuts + [(Name.descriptions, PowerCut.whole.prefix(8_000), true)] {
            for isUpdated in [false, true] {
                let world = try await makeWorld(), place = world.second.appendingPathComponent(name), told = "\(name), \(left.count), \(isUpdated)"
                var newest = try nextVersion(world) { try PowerCut.whole.write(to: $0.appendingPathComponent(name)) }.manifestName
                _ = try await world.fetch.update(package: world.second, to: newest, takesDerivedText: false)
                if isUpdated {
                    newest = try nextVersion(world) { try self.write("{\"segments\":[]}", as: Name.transcript, in: $0) }.manifestName
                }
                try left.write(to: place)
                try damagePointer(in: world.second)

                _ = try await mend(world.second, to: newest, in: world)
                // What a sync does before it sends anything.
                try await world.fetch.restoreRemnants(in: world.second, mayFetch: { _ in true }, mayReplace: { true })
                do {
                    _ = try world.secondBackup.back(up: world.second, bookID: bookID)
                } catch is StoreBackup.FilesAreAway {
                    try await world.fetch.fetch(package: world.second)
                }
                XCTAssertEqual(try Data(contentsOf: place), isChange ? left : PowerCut.whole, told)
                XCTAssertEqual(try keptFileNames(in: world.second).count, isChange ? 1 : 0, told)
                let next = try world.secondBackup.back(up: world.second, bookID: bookID).manifestName
                XCTAssertEqual(next == newest, !isChange, told)
            }
        }
    }

    /// The power went as another device's version came in, so some of its files are there and some of the old ones still
    /// are. None is a change made here: the old ones went up over the new ones, where the package was nearer to the newest
    /// version. The update goes on, and nothing goes up. Where no old one tells of it, a file that hasn't come is away.
    func testAnUpdateThatWasStoppedGoesOnAfterADamagedPointer() async throws {
        let new = [Name.book: "The book, corrected.", Name.descriptions: "{\"pictures\":2}", Name.transcript: "{\"segments\":[]}"]
        for dropsDescriptions in [false, true] {
            for arrived in [[], [Name.book], [Name.descriptions], [Name.transcript], [Name.book, Name.transcript], [Name.book, Name.descriptions]] {
                let world = try await makeWorld()
                let next = try nextVersion(world) { package in
                    for (name, words) in new { try self.write(words, as: name, in: package) }
                    if dropsDescriptions { try FileManager.default.removeItem(at: package.appendingPathComponent(Name.descriptions)) }
                }
                for name in arrived where !(dropsDescriptions && name == Name.descriptions) {
                    try write(XCTUnwrap(new[name]), as: name, in: world.second)
                }
                try damagePointer(in: world.second)
                let outcome = try await mend(world.second, to: next.manifestName, in: world)
                XCTAssertFalse(outcome.keptBothFiles)
                let isAway = !dropsDescriptions && arrived == [Name.book, Name.descriptions]
                XCTAssertEqual(StoreFetch.isMissingFiles(world.second), isAway, "\(arrived)")
                if isAway { try await world.fetch.fetch(package: world.second) }
                for (name, words) in new {
                    XCTAssertEqual(
                        text(of: name, in: world.second), dropsDescriptions && name == Name.descriptions ? nil : words, "\(name) after \(arrived)"
                    )
                }
                XCTAssertEqual(try keptFiles(in: world.second), [])
                XCTAssertEqual(try world.secondBackup.back(up: world.second, bookID: bookID).manifestName, next.manifestName, "\(arrived)")
            }
        }
    }

    /// The power went as another device's version came in, and a later one followed before the package held it. What was there
    /// of either version is no change made here. It went up as one: older pictures came back on every device, so did a
    /// transcript that had been deleted, a second file of the book lay beside the one in use, and each track was kept twice.
    func testWhatCameOfAVersionIsNoChangeOnceALaterOneFollowedADamagedPointer() async throws {
        let corrected = "The book, corrected.", second = "Second Edition.txt", third = "Third Edition.txt"
        let tracks = (1...4).map { "disc/0\($0).mp3" }, capitals = "disc/01.MP3"
        /// What each version writes or, where there are no words, deletes; and which file of the first had come.
        let cases: [(first: [String: String?], came: String, later: [String: String?])] = [
            ([Name.book: corrected, Name.descriptions: "{\"pictures\":2}"], Name.descriptions, [Name.descriptions: "{\"pictures\":3}"]),
            ([Name.book: corrected, Name.descriptions: "{\"pictures\":2}"], Name.book, [Name.book: "The book, corrected again."]),
            ([Name.book: corrected, Name.transcript: "{\"segments\":[]}"], Name.transcript, [Name.transcript: nil]),
            ([Name.book: nil, second: "The second edition."], second, [second: nil, third: "The third edition."]),
            ([tracks[0]: "Trimmed.", tracks[1]: "Trimmed too."], tracks[0], [tracks[0]: "Trimmed again."]),
            // The first track has only its name in other capitals: taken for two files, one went, and with it the track.
            ([tracks[0]: nil, capitals: "The same.", tracks[1]: "Trimmed.", tracks[2]: "Trimmed."], capitals, [tracks[1]: "Trimmed again."]),
        ]
        for (first, came, later) in cases {
            // The first sync can have had to put the update off, as where the disk is full. The pointer is written by then.
            for isPutOff in [false, true] {
                let world = try await makeWorld(), told = "\(came) had come, put off: \(isPutOff)"
                /// The next version, which writes and deletes what `changes` says. It deletes first: a volume that ignores
                /// capitals has one file for two names that differ in them.
                func version(_ changes: [String: String?]) throws -> String {
                    try nextVersion(world) { package in
                        for (name, words) in changes where words == nil {
                            try FileManager.default.removeItem(at: package.appendingPathComponent(name))
                        }
                        for (name, words) in changes { if let words { try self.write(words, as: name, in: package) } }
                    }.manifestName
                }
                for package in [world.first, world.second] {
                    try FileManager.default.createDirectory(at: package.appendingPathComponent("disc"), withIntermediateDirectories: true)
                }
                let start = try version(Dictionary(uniqueKeysWithValues: tracks.map { ($0, "The same.") }))
                _ = try await world.fetch.update(package: world.second, to: start, takesDerivedText: false)

                let middle = try version(first)
                if came == capitals { try respell(tracks[0], as: came, in: world.second) }
                try write(XCTUnwrap(first[came] ?? nil), as: came, in: world.second)
                try damagePointer(in: world.second)
                if isPutOff { try await world.fetch.mendPointer(in: world.second, of: bookID, newest: middle) }
                let newest = try version(later)
                if !isPutOff { try await world.fetch.mendPointer(in: world.second, of: bookID, newest: newest) }

                let outcome = try await world.fetch.update(package: world.second, to: newest, takesDerivedText: false)
                XCTAssertFalse(outcome.keptBothFiles, told)
                for name in Set(tracks).union(first.keys).union(later.keys) {
                    XCTAssertEqual(text(of: name, in: world.second), text(of: name, in: world.first), "\(name), where \(told)")
                }
                XCTAssertEqual(try keptFiles(in: world.second), [])
                XCTAssertEqual(try world.secondBackup.back(up: world.second, bookID: bookID).manifestName, newest, "went up, where \(told)")
            }
        }
    }

    /// The power went after this device's next version was copied and before it was recorded. That version is no other
    /// device's, and what it changed is still to go up.
    func testAVersionThatWasNeverRecordedStaysAChangeAfterADamagedPointer() async throws {
        let world = try await makeWorld(), ours = "The book, corrected here."
        try write(ours, as: Name.book, in: world.first)
        _ = try world.backup.back(up: world.first, bookID: bookID)
        try damagePointer(in: world.first)
        let outcome = try await mend(world.first, to: world.manifest, in: world)
        XCTAssertFalse(outcome.keptBothFiles)
        XCTAssertEqual(text(of: Name.book, in: world.first), ours, "set aside for the version before it")
        XCTAssertEqual(look(world.first, world), .changed)
        let next = try world.backup.back(up: world.first, bookID: bookID)
        XCTAssertEqual(next.manifest.files.first { $0.path == Name.book }?.sha256, try FileDigest.sha256(of: world.first.appendingPathComponent(Name.book)))
    }

    /// Both devices made a version of the first one, and the other device's counts, which left the book's file as it was. The
    /// file changed here stays in use and goes up again (FU20), also where the pointer that knew of it is damaged.
    func testAVersionThatLostStaysAChangeAfterADamagedPointer() async throws {
        let ours = "The book, corrected here."
        for isDamaged in [false, true] {
            let world = try await makeWorld()
            _ = try nextVersion(of: bookID, in: world.second, by: world.secondBackup) { try self.write(ours, as: Name.book, in: $0) }
            let theirs = try nextVersion(world) { try self.write("{\"pictures\":2}", as: Name.descriptions, in: $0) }.manifestName
            if isDamaged {
                try damagePointer(in: world.second)
                try await world.fetch.mendPointer(in: world.second, of: bookID, newest: theirs)
            }
            let outcome = try await world.fetch.update(package: world.second, to: theirs, takesDerivedText: false)
            XCTAssertEqual(outcome.changedPaths, [Name.descriptions], "\(isDamaged)")
            XCTAssertEqual(text(of: Name.book, in: world.second), ours, "\(isDamaged)")
            XCTAssertEqual(look(world.second, world, recorded: theirs, held: theirs), .changed, "\(isDamaged)")
        }
    }

    /// While the newest version hasn't come from iCloud Drive, nothing can be mended, and no sync reads the book to try: every
    /// sync read all of it.
    func testAPackageIsNotReadBeforeTheVersionToMendItByIsHere() async throws {
        let world = try await makeWorld(), book = world.second.appendingPathComponent(Name.book)
        try damagePointer(in: world.second)
        // Reading it would fail first.
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: book.path)
        world.drive.setNotDownloaded(world.manifest)
        do {
            try await world.fetch.mendPointer(in: world.second, of: bookID, newest: world.manifest)
            XCTFail("mended by nothing")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased())) }
        XCTAssertTrue(StoreFetch.isPointerDamaged(in: world.second))
    }

    /// The book's files were freed, or never downloaded, and its pointer is damaged. The book is In Cloud again, and a
    /// download brings it.
    func testABookThatIsNotHereIsInTheCloudAgainAfterADamagedPointer() async throws {
        let world = try await makeWorld()
        for name in [Name.book, Name.descriptions] { try FileManager.default.removeItem(at: world.second.appendingPathComponent(name)) }
        try damagePointer(in: world.second)
        _ = try await mend(world.second, to: world.manifest, in: world)
        XCTAssertTrue(StoreFetch.isMissingFiles(world.second))
        try await world.fetch.fetch(package: world.second)
        XCTAssertEqual(text(of: Name.book, in: world.second), "The book, as it was first imported.")
        XCTAssertEqual(text(of: Name.descriptions, in: world.second), "{\"pictures\":1}")
    }

    /// The book's file was replaced here by one of another name, which hasn't gone up, and the note of that went with the
    /// pointer. The book's record opens the new file, so the old one doesn't come back beside it. Nothing vouches for any
    /// other file that is gone: it is away, and stays in the book.
    func testAFileReplacedBeforeThePointerWasDamagedStaysReplaced() async throws {
        let page = "page.html", words = "The page that took its place."
        for losesDescriptions in [false, true] {
            let world = try await makeWorld()
            try write(words, as: page, in: world.first)
            try Book(
                id: bookID, title: "First", format: .txt, filePath: world.first.appendingPathComponent(page).path, md5Hash: "first",
                tmbDirectoryName: world.first.lastPathComponent
            ).makeBookInfo().saveRecord(to: world.first)
            for name in [Name.book] + (losesDescriptions ? [Name.descriptions] : []) {
                try FileManager.default.removeItem(at: world.first.appendingPathComponent(name))
            }
            try damagePointer(in: world.first)
            _ = try await mend(world.first, to: world.manifest, in: world)
            XCTAssertEqual(StoreFetch.pointer(in: world.first)?.deleted, [Name.book: page])
            XCTAssertEqual(StoreFetch.isMissingFiles(world.first), losesDescriptions)
            if losesDescriptions { try await world.fetch.fetch(package: world.first) }

            let next = try world.backup.back(up: world.first, bookID: bookID)
            _ = try await world.fetch.update(package: world.second, to: next.manifestName, takesDerivedText: false)
            for package in [world.first, world.second] {
                XCTAssertEqual(text(of: page, in: package), words)
                XCTAssertNil(text(of: Name.book, in: package))
                XCTAssertEqual(text(of: Name.descriptions, in: package), "{\"pictures\":1}")
            }
            XCTAssertEqual(try keptFiles(in: world.second), ["The book, as it was first imported."])
        }
    }

    /// A pointer that a later TextMouth wrote is not damaged. It stays as it is, and so does a package that has none, and
    /// one that came into use.
    func testOnlyADamagedPointerIsWrittenAnew() async throws {
        let world = try await makeWorld(), later = "{\"formatVersion\":99}"
        let file = world.first.appendingPathComponent(StorePointer.fileName)
        for (rest, isInUse) in [(later, false), (nil, false), ("{", true)] {
            if let rest { try write(rest, as: StorePointer.fileName, in: world.first) } else { try FileManager.default.removeItem(at: file) }
            XCTAssertEqual(look(world.first, world), isInUse ? .holdsAnotherVersion : .unchanged)
            do {
                try await world.fetch.mendPointer(in: world.first, of: bookID, newest: world.manifest, mayReplace: { !isInUse })
                XCTFail("written over: \(rest ?? "nothing")")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(text(of: StorePointer.fileName, in: world.first), rest)
        }
    }
}
