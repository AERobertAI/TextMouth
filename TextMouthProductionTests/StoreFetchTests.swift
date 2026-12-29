import CryptoKit
import os
import XCTest
@testable import TextMouthParsers
@testable import TextMouth

/// A book fetched from the store onto a device that lacks it (FR43, section
/// 6): checked against each blob's name and size, staged, then moved in, the
/// device's own record kept, a stop resumed, and a damaged blob never in the package.
final class StoreFetchTests: XCTestCase {
    /// A made-up book.
    private let bookID = UUID(uuidString: "55555555-5555-5555-5555-555555555555") ?? UUID()

    /// A world: one device backed a book up, another holds a placeholder for it.
    private struct World {
        var drive: SyncTestDrive
        var fetch: StoreFetch
        var backup: StoreBackupResult
        var placeholder: URL
        var original: URL
    }

    /// Backs up a book of three files and makes the other device's placeholder.
    /// Without a recorded source the content.md.* entry has exactly the
    /// old fields, as it did before B141.
    /// `beside` are further files of the package, by their names.
    private func makeWorld(
        named source: String = "book.txt", recorded: Bool = true, content: Data = Data("the book's text, long enough to matter".utf8),
        beside: [String: String] = [:]
    ) throws -> World {
        let sandbox = try makeSandboxDirectory("store-fetch")
        let original = sandbox.appendingPathComponent("A.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        try content.write(to: original.appendingPathComponent(source))
        try Data("{\"title\":\"Theirs\"}".utf8).write(to: original.appendingPathComponent("bookInfo.json"))
        try Data("an index".utf8).write(to: original.appendingPathComponent("contentIndex.json"))
        for (name, text) in beside { try Data(text.utf8).write(to: original.appendingPathComponent(name)) }
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let writer = StoreBackup(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("StagingA"))
        let backup = try writer.back(up: original, bookID: bookID, source: recorded ? source : nil)

        // The other device: its own record, and a pointer naming the manifest, every file away.
        let placeholder = sandbox.appendingPathComponent("B.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: placeholder, withIntermediateDirectories: true)
        try Data("{\"title\":\"Mine\"}".utf8).write(to: placeholder.appendingPathComponent("bookInfo.json"))
        let pointer = StoreFetch.placeholderPointer(storeID: storeID, manifestName: backup.manifestName, manifest: backup.manifest)
        try StoreFetch.write(pointer, in: placeholder)
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("StagingB"))
        return World(drive: drive, fetch: fetch, backup: backup, placeholder: placeholder, original: original)
    }

    /// A 0.6.9 download writes just these five fields into each pointer
    /// entry. Its record does not yet name the file.
    private func downloadWithOlderVersion(_ world: World) async throws {
        try await world.fetch.fetch(package: world.placeholder)
        var theirs = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        theirs.files = theirs.files.map {
            StorePointer.File(path: $0.path, sha256: $0.sha256, size: $0.size, modified: $0.modified, onThisDevice: $0.onThisDevice)
        }
        try StoreFetch.write(theirs, in: world.placeholder)
    }

    /// Decode and write exactly the fields both earlier releases knew.
    /// In particular they must still see the source under its usual role.
    private struct EarlierManifest: Codable {
        struct File: Codable {
            var path, sha256, blob, role: String
            var size: Int64
        }
        var formatVersion: Int
        var bookID: UUID
        var files: [File]
    }

    /// A device that skipped the book's update backs up new descriptions
    /// with its own source, possibly revised. 0.6.9 calls a kept name "other",
    /// but both 0.6.9 and 0.6.10 call content.md.notes.txt "content".
    /// They list every other book file of the package too (`others`).
    private func publishFromOlderVersion(
        _ count: Int, named name: String, in world: World, role: String? = "other", revision: Data? = nil,
        beside others: [String: String] = [:]
    ) throws -> String {
        let folder = world.fetch.folder.bookFolder(bookID)
        let original = try Data(contentsOf: folder.appendingPathComponent(world.backup.manifestName))
        var listed = try JSONDecoder().decode(EarlierManifest.self, from: original)
        XCTAssertEqual(listed.formatVersion, 1)
        /// Uploads `data`, unless its blob is there, and returns its entry.
        func upload(_ data: Data, as path: String, role: String) throws -> EarlierManifest.File {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let blob = SyncNames.blobName(sha256: digest, pathExtension: (path as NSString).pathExtension)
            do {
                try world.drive.write(data, to: folder.appendingPathComponent(blob), replacing: false)
            } catch SyncProblem.exists {}
            return EarlierManifest.File(path: path, sha256: digest, blob: blob, role: role, size: Int64(data.count))
        }
        let index = try XCTUnwrap(listed.files.firstIndex { $0.path == name })
        XCTAssertEqual(listed.files[index].role, "content")
        if let role {
            listed.files[index].role = role
            if let revision { listed.files[index] = try upload(revision, as: name, role: role) }
        } else {
            listed.files.removeAll { $0.path == name }
        }
        for (path, text) in others { listed.files.append(try upload(Data(text.utf8), as: path, role: "content")) }
        listed.files.append(try upload(Data("descriptions \(count)".utf8), as: TextMouthPaths.pictureDescriptionsFileName, role: "other"))
        listed.files.sort { $0.path < $1.path }
        let bytes = try SyncFormats.encode(listed)
        let manifestName = StoreBackup.manifestName(for: bytes)
        try world.drive.write(bytes, to: folder.appendingPathComponent(manifestName), replacing: false)
        return manifestName
    }

    /// Saves the record of a book whose row names `file`.
    private func saveRecord(naming file: URL) throws {
        let package = file.deletingLastPathComponent()
        try Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                 md5Hash: "notes", tmbDirectoryName: package.lastPathComponent).makeBookInfo().saveRecord(to: package)
    }

    /// A placeholder made from a row alone: its pointer names the version
    /// `manifest` and lists no file yet.
    private func makeBarePlaceholder(_ world: World, for manifest: String) throws {
        try StoreFetch.write(StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: world.fetch.storeID, bookID: bookID,
            manifest: manifest, uploaded: manifest, files: []
        ), in: world.placeholder)
    }

    /// 0.6.10 advances the pointer to another device's manifest but
    /// keeps its own digest and time for a file it thinks is derived.
    private func missUpdate(on package: URL, named name: String, to manifest: String) throws {
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        let file = package.appendingPathComponent(name)
        let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == name })
        pointer.files[index] = StorePointer.File(path: name, sha256: try FileDigest.sha256(of: file),
                                                 size: StoreBackup.size(of: file), modified: StoreFetch.modified(file), onThisDevice: true)
        pointer.manifest = manifest
        pointer.uploaded = manifest
        try StoreFetch.write(pointer, in: package)
        let book = Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                        md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
    }

    /// 0.6.10 can send a real replacement along with its descriptions.
    /// Before restoring the known version, keep the other writer's bytes
    /// where the reader can recover them, even on a later retry (B141).
    func testRevisionSentByAnOlderWriterSurvivesTheNextMarkedBackup() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name)
        let package = world.original
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let revision = Data("The new minutes written on the older Mac.".utf8)
        let first = try publishFromOlderVersion(1, named: name, in: world, role: "content", revision: revision)
        let old = try Data(contentsOf: package.appendingPathComponent(name))
        let digest = SHA256.hash(data: revision).map { String(format: "%02x", $0) }.joined()
        let copy = package.appendingPathComponent(PackageFileNames.keptDownloadPrefix + digest)

        // A failed copy must stop the update before it advances the pointer.
        try Data("Another file".utf8).write(to: copy)
        do {
            _ = try await world.fetch.update(package: package, to: first, takesDerivedText: false)
            XCTFail("the revision was passed over without a recoverable copy")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(StoreFetch.pointer(in: package)?.manifest, world.backup.manifestName)
        try FileManager.default.removeItem(at: copy)
        _ = try await world.fetch.update(package: package, to: first, takesDerivedText: false)
        XCTAssertEqual(try Data(contentsOf: copy), revision)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(name)), old)
        let restored = try backup.back(up: package, bookID: bookID, source: name)
        try backup.markUploaded(package: package, bookID: bookID, result: restored)
        XCTAssertFalse(restored.manifest.files.contains { $0.path == copy.lastPathComponent })

        // The older writer takes that version without taking its bytes.
        // If it upgrades just as another update comes, its edit survives too.
        let folder = world.fetch.folder.bookFolder(bookID)
        let manifest = try SyncFormats.decodeManifest(Data(contentsOf: folder.appendingPathComponent(first)), named: first)
        try StoreFetch.write(StoreFetch.placeholderPointer(storeID: backup.storeID, manifestName: first, manifest: manifest),
                             in: world.placeholder)
        try await downloadWithOlderVersion(world)
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent(name)), revision)
        try missUpdate(on: world.placeholder, named: name, to: restored.manifestName)
        try Data("More descriptions".utf8).write(to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
        let latest = try backup.back(up: package, bookID: bookID, source: name)
        _ = try await world.fetch.update(package: world.placeholder, to: latest.manifestName, takesDerivedText: false)
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent(copy.lastPathComponent)), revision)
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent(name)), old)
    }

    /// Advancing the version alone leaves a stale digest on the older
    /// device. After upgrading, unrelated changes must never publish
    /// those stale bytes as a new revision, even from a full fetch.
    func testUpgradeChecksTheNamedManifestBeforeSendingAnOlderDownload() async throws {
        for fullFetch in [false, true] {
            let name = "content.md.notes.txt"
            let world = try makeWorld(named: name)
            try await downloadWithOlderVersion(world)
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            let revised = Data("A new edition from the other device.".utf8)
            try revised.write(to: world.original.appendingPathComponent(name))
            let next = try backup.back(up: world.original, bookID: bookID, source: name)
            let package = world.placeholder
            try missUpdate(on: package, named: name, to: next.manifestName)
            let local = package.appendingPathComponent(name)
            let older = try Data(contentsOf: local)
            let digest = try FileDigest.sha256(of: local)
            let copy = package.appendingPathComponent(PackageFileNames.keptDownloadPrefix + digest)
            try Data("descriptions".utf8).write(to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
            if fullFetch {
                try await world.fetch.fetch(package: package)
            } else {
                XCTAssertEqual(StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: next.manifestName,
                                                held: next.manifestName, source: name), .holdsAnotherVersion)
                let update = try await world.fetch.update(package: package, to: next.manifestName, takesDerivedText: false)
                XCTAssertTrue(update.changedContent)
            }
            XCTAssertEqual(try Data(contentsOf: local), revised)
            XCTAssertEqual(try Data(contentsOf: copy), older)
            XCTAssertEqual(StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: next.manifestName,
                                            held: next.manifestName, source: name), .changed)
            let sent = try backup.back(up: package, bookID: bookID, source: name)
            XCTAssertEqual(sent.manifest.files.first { $0.path == name }?.sha256, next.manifest.files.first { $0.path == name }?.sha256)
            XCTAssertFalse(sent.manifest.files.contains { $0.path == copy.lastPathComponent })
        }
    }

    /// With two older writers neither side has the new mark. A failed
    /// first fetch must not promote the stale local digest on retry.
    func testInterruptedUpgradeOfTwoUnmarkedCopiesKeepsBothRevisions() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name, recorded: false)
        try await downloadWithOlderVersion(world)
        let package = world.placeholder
        let file = package.appendingPathComponent(name)
        let old = try Data(contentsOf: file)
        let kept = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: file))
        let revised = Data("Minutes from an older device.".utf8)
        let latest = try publishFromOlderVersion(1, named: name, in: world, role: "content", revision: revised)
        try missUpdate(on: package, named: name, to: latest)
        let digest = SHA256.hash(data: revised).map { String(format: "%02x", $0) }.joined()
        let blob = SyncNames.blobName(sha256: digest, pathExtension: "txt")
        world.drive.setNotDownloaded(blob)
        do {
            try await world.fetch.fetch(package: package)
            XCTFail("the revision has not reached this device yet")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased())) }
        XCTAssertEqual(try Data(contentsOf: file), old)
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        world.drive.setNotDownloaded(blob, false)
        try await world.fetch.fetch(package: package)
        XCTAssertEqual(try Data(contentsOf: file), revised)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(kept)), old)
        XCTAssertFalse(StoreBackup.looksChanged(package, since: try XCTUnwrap(StoreFetch.pointer(in: package))))
    }

    /// Downloads what Remove Download sent away from the sync folder, as
    /// iCloud Drive does when it is asked for a file.
    private func letTheDriveDownloadAgain(_ world: World) throws {
        for item in try world.drive.list(world.fetch.folder.bookFolder(bookID)) {
            world.drive.setNotDownloaded(item.name, false)
        }
    }

    /// Each spelling can already belong to a real book. A sibling
    /// safety copy must stay out of both the index and cloud checks.
    func testRebuildRecognizesTheRecordedSourceEvenBesideKeptCopies() throws {
        let library = try makeSandboxDirectory("reserved-source")
        let names = ["content.md.edited-notes.txt", "bookInfo.json.edited-a.txt",
                     "contentIndex.json.edited-b.txt", "transcript.json.edited-c.txt",
                     "storeCopy.edited-" + String(repeating: "b", count: 64)]
        let bytes = Data("The book itself".utf8)
        for name in names {
            let package = library.appendingPathComponent(UUID().uuidString + ".tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let source = package.appendingPathComponent(name)
            try bytes.write(to: source)
            let book = Book(title: name, format: .txt, filePath: source.path, md5Hash: name,
                            tmbDirectoryName: package.lastPathComponent)
            try book.makeBookInfo().save(to: package)
            let listed = try StoreBackup.files(of: package)
            XCTAssertEqual(listed.filter { $0.role == "content" }.map(\.path), [name])
            XCTAssertTrue(PackageFileNames.isKeptCopy(name), name)
            XCTAssertFalse(PackageFileNames.isKeptCopy(name, source: name.uppercased()), name)
            XCTAssertFalse(FeedItemPackage.holdsListenersFiles(package), name)
            let copy = try XCTUnwrap(BookTextEditSessions.keepCopy(
                of: package.appendingPathComponent("content.md"), bytes: bytes
            ))
            XCTAssertNotEqual(copy, source, name)
            XCTAssertTrue(FeedItemPackage.holdsListenersFiles(package), name)
            XCTAssertEqual(try PhoneKeptCopy.list(in: package, excluding: source).map(\.id), [copy])
        }
        var rebuilt = Library()
        XCTAssertEqual(FileImportService.adoptOrphanedTMBPackages(library: &rebuilt, libraryDirectory: library), names.count)
        XCTAssertEqual(Set(rebuilt.books.map { $0.bookFileURL.lastPathComponent }), Set(names))
        XCTAssertFalse(PackageFileNames.isPackageContentName("content.md", source: "content.md"))
    }

    /// No record on either side names this path yet. The row tells
    /// backup, then the manifest and pointer must carry it on their own.
    func testReservedSourceTravelsThroughFetchUpdateAndRemoveDownload() async throws {
        let name = "content.md.edited-notes.txt"
        let world = try makeWorld(named: name)
        let folder = world.fetch.folder
        let storeID = world.fetch.storeID
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: world.fetch.staging)
        let source = world.original.appendingPathComponent(name)
        let destination = world.placeholder.appendingPathComponent(name)
        let safetyCopy = world.original.appendingPathComponent("content.md.edited-1")
        try Data("local edit".utf8).write(to: safetyCopy)
        XCTAssertEqual(world.backup.manifest.contentPath, name)
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        XCTAssertTrue(pointer.files.contains { $0.path == name && !$0.onThisDevice })
        let fetched = try await world.fetch.fetch(package: world.placeholder)
        XCTAssertEqual(fetched, name)
        XCTAssertEqual(try Data(contentsOf: destination), try Data(contentsOf: source))

        // A stop after fetch, before the row and record are saved,
        // must not publish an apparent deletion on the next backup.
        let placeholderName = SyncPlaceholder.defaultContentName
        let stale = try backup.back(up: world.placeholder, bookID: bookID, source: placeholderName)
        XCTAssertEqual(stale.manifest.contentPath, name)
        XCTAssertEqual(stale.manifestName, world.backup.manifestName)
        let row = Book(id: bookID, title: "Notes", format: .txt,
                       filePath: world.placeholder.appendingPathComponent(placeholderName).path,
                       md5Hash: "notes", tmbDirectoryName: world.placeholder.lastPathComponent)
        try row.makeBookInfo().saveRecord(to: world.placeholder)
        var rebuilt = Library()
        FileImportService.adoptOrphanedTMBPackages(library: &rebuilt, libraryDirectory: world.placeholder.deletingLastPathComponent())
        XCTAssertEqual(rebuilt.books.first?.bookFileURL.lastPathComponent, name)

        let first = try XCTUnwrap(StoreFetch.pointer(in: world.original))
        XCTAssertFalse(StoreBackup.looksChanged(world.original, since: first, source: name))
        let revised = Data("Revised words".utf8)
        try revised.write(to: source)
        XCTAssertTrue(StoreBackup.looksChanged(world.original, since: first, source: name))
        let next = try backup.back(up: world.original, bookID: bookID, source: name)
        XCTAssertNotEqual(next.manifestName, first.manifest)
        XCTAssertEqual(next.manifest.contentPath, name)
        XCTAssertFalse(next.manifest.files.contains { $0.path == safetyCopy.lastPathComponent })
        try backup.markUploaded(package: world.original, bookID: bookID, result: next)
        let outcome = try await world.fetch.update(package: world.placeholder, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(outcome.changedContent)
        XCTAssertEqual(try Data(contentsOf: destination), revised)

        // Even an older manifest that lacks this path must never delete it.
        var omitted = next.manifest
        omitted.files.removeAll { $0.path == name }
        let current = try XCTUnwrap(StoreFetch.pointer(in: world.original))
        let plan = StoreUpdatePlan.make(from: current, to: omitted, takesDerivedText: false, mayBeOlder: { _, _ in true }, added: { [] }) { _ in
            .holding(sha256: current.files.first { $0.path == name }?.sha256 ?? "")
        }
        XCTAssertFalse(plan.remove.contains(name))

        let removal = StoreRemoval(folder: folder, storeID: storeID, staging: world.fetch.staging)
        let result = try await removal.removeDownload(of: world.original, bookID: bookID, mayDownload: true)
        XCTAssertEqual(result.freedBytes, Int64(revised.count))
        XCTAssertTrue(StoreFetch.isMissingFiles(world.original))
        XCTAssertEqual(try Data(contentsOf: safetyCopy), Data("local edit".utf8))
        try letTheDriveDownloadAgain(world)
        try await world.fetch.fetch(package: world.original)
        XCTAssertEqual(try Data(contentsOf: source), revised)
    }

    /// A replacement can already be on disk with its predecessor's pointer.
    /// No fresh import should be needed to send the revised source (B141).
    func testAnExistingSourceNamedLikeTheCacheSendsItsNewBytes() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name, recorded: false)
        let old = try XCTUnwrap(world.backup.manifest.files.first { $0.path == name })
        XCTAssertEqual(old.role, "content")
        XCTAssertNil(old.cacheNamedSource)
        try await downloadWithOlderVersion(world)
        let package = world.placeholder
        let source = package.appendingPathComponent(name)
        let book = Book(id: bookID, title: "Notes", format: .txt, filePath: source.path,
                        md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)

        // Even when both digests agree, the old pointer needs checking
        // once. No backup may turn an unchecked copy into a marked one.
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { error in
            XCTAssertTrue(error is StoreBackup.FilesAreAway)
        }
        let checked = try await world.fetch.update(package: package, to: world.backup.manifestName, takesDerivedText: false)
        XCTAssertFalse(checked.changedContent)
        let prior = try XCTUnwrap(StoreFetch.pointer(in: package))
        XCTAssertEqual(prior.files.first { $0.path == name }?.cacheNamedSource, true)

        // A re-read and the copy kept of an edit change no source bytes.
        let kept = "content.md.edited-20261220T081530Z-2"
        for path in ["content.md", "contentIndex.json", kept] {
            try Data("local reading".utf8).write(to: package.appendingPathComponent(path))
        }
        XCTAssertFalse(StoreBackup.looksChanged(package, since: prior))
        XCTAssertEqual(try backup.back(up: package, bookID: bookID).manifestName, prior.manifest)

        let revised = Data("The revised minutes.".utf8)
        try revised.write(to: source)
        XCTAssertTrue(StoreBackup.looksChanged(package, since: prior))
        XCTAssertTrue(StoreBackup.looksChanged(package, since: prior, source: name))
        let next = try backup.back(up: package, bookID: bookID)
        XCTAssertNotEqual(next.manifestName, prior.manifest)
        XCTAssertTrue(StoreBackup.needsNewManifest(existing: world.backup.manifest, files: next.manifest.files))
        XCTAssertEqual(next.manifest.contentPath, name)
        XCTAssertFalse(next.manifest.files.contains { $0.path == kept })
        try backup.markUploaded(package: package, bookID: bookID, result: next)
        let update = try await world.fetch.update(package: world.original, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(update.changedPaths, [name])
        XCTAssertTrue(update.changedContent)
        XCTAssertEqual(try Data(contentsOf: world.original.appendingPathComponent(name)), revised)
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.original.appendingPathComponent("content.md").path))
        XCTAssertEqual(try Data(contentsOf: world.original.appendingPathComponent("contentIndex.json")), Data("an index".utf8))
        XCTAssertFalse(StoreBackup.looksChanged(package, since: try XCTUnwrap(StoreFetch.pointer(in: package))))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(kept)), Data("local reading".utf8))

        // The receiver's row can still have its placeholder name after a
        // stop. Its pointer must suffice until the row has been saved.
        let pending = try backup.back(up: world.original, bookID: bookID, source: SyncPlaceholder.defaultContentName)
        XCTAssertEqual(pending.manifestName, next.manifestName)
    }

    /// An older import and an ordinary new import can meet at Replace
    /// Existing (B141). The old source must neither take over the row
    /// nor travel as a second book on the next backup.
    func testAnOlderImportTakesAReplacementWithAnOrdinaryName() async throws {
        try await checkReplacement(named: "book.txt", replacing: .checked)
    }

    /// Whether the bytes on disk are known to be the earlier edition.
    private enum EarlierEdition { case checked, edited, unchecked }

    /// Replace Existing can take a differently named file. Once the old
    /// edition is checked, only a revision made here needs a kept copy.
    func testRenamedReplacementRetiresOnlyTheCheckedEdition() async throws {
        for edition in [EarlierEdition.checked, .edited, .unchecked] {
            try await checkReplacement(named: "notes.txt", replacing: edition)
        }
        // On a case-insensitive volume retiring the old spelling
        // here would also delete the file named by the record.
        XCTAssertFalse(StoreBackup.isReplacedSource("content.md.notes.txt", by: "Content.md.notes.txt"))
    }

    /// An older download is checked on upgrade before the replacement
    /// arrives. A local edit after that check is absent from the store.
    private func checkReplacement(named newName: String, replacing edition: EarlierEdition) async throws {
        let name = "content.md.edited.txt"
        let world = try makeWorld(named: name, recorded: false)
        try await downloadWithOlderVersion(world)
        let peer = world.placeholder
        let old = peer.appendingPathComponent(name)
        let earlier = Book(id: bookID, title: "Notes", format: .txt, filePath: old.path,
                           md5Hash: "notes", tmbDirectoryName: peer.lastPathComponent)
        try earlier.makeBookInfo().saveRecord(to: peer)
        _ = try await world.fetch.update(package: peer, to: world.backup.manifestName, takesDerivedText: false)
        let checked = try XCTUnwrap(StoreFetch.pointer(in: peer)?.files.first { $0.path == name })
        XCTAssertTrue(checked.isCacheNamedSource)
        XCTAssertEqual(checked.sha256, try FileDigest.sha256(of: old))
        let localEdit = edition != .checked
        if localEdit { try Data("A revision on this device.".utf8).write(to: old) }
        if edition == .unchecked {
            // An older device can have written the revision's digest
            // under a manifest that never contained it.
            try missUpdate(on: peer, named: name, to: world.backup.manifestName)
        }
        let original = try Data(contentsOf: old)
        let kept = peer.appendingPathComponent(PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: old)))
        let replacement = world.original.deletingLastPathComponent().appendingPathComponent("Revised.tmb")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        let revised = Data("The second copy.".utf8)
        let file = replacement.appendingPathComponent(newName)
        try revised.write(to: file)
        let book = Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                        md5Hash: "notes", tmbDirectoryName: replacement.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: replacement)
        try handOn(StoreFetch.pointer(in: world.original), to: replacement)
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let result = try backup.back(up: replacement, bookID: bookID, source: newName)
        try backup.markUploaded(package: replacement, bookID: bookID, result: result)
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: replacement))
        XCTAssertFalse(pointer.files.contains { $0.path == name })
        XCTAssertTrue(StoreBackup.travels(newName))
        XCTAssertFalse(StoreBackup.travels(name))

        // The host records the new source after applying the update.
        let update = try await world.fetch.update(package: peer, to: result.manifestName, takesDerivedText: false)
        XCTAssertEqual(update.contentPath, newName)
        // A change made here since the file was checked is told; what an older TextMouth left unclear isn't (B161).
        XCTAssertEqual(update.keptBothFiles, edition == .edited)
        XCTAssertEqual(update.changedPaths, [newName, name].sorted())
        let source = peer.appendingPathComponent(newName)
        XCTAssertEqual(try Data(contentsOf: source), revised)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(FileManager.default.fileExists(atPath: kept.path), localEdit)
        if localEdit { XCTAssertEqual(try Data(contentsOf: kept), original) }
        try book.makeBookInfo().saveRecord(to: peer)
        XCTAssertFalse(StoreBackup.looksChanged(peer, since: try XCTUnwrap(StoreFetch.pointer(in: peer))))
        let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let removed = try await removal.removeDownload(of: peer, bookID: bookID, mayDownload: true)
        XCTAssertEqual(removed.freedBytes, Int64(revised.count))
        try letTheDriveDownloadAgain(world)
        let fetched = try await world.fetch.fetch(package: peer)
        XCTAssertEqual(fetched, newName)
        XCTAssertEqual(try Data(contentsOf: source), revised)
        XCTAssertEqual(FileManager.default.fileExists(atPath: kept.path), localEdit)
        if localEdit { XCTAssertEqual(try Data(contentsOf: kept), original) }

        // A device that took this replacement on 0.6.10 still has
        // the previous file. An unrelated upload must leave it here.
        try original.write(to: old)
        try Data("Descriptions".utf8).write(to: peer.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
        let later = try backup.back(up: peer, bookID: bookID, source: newName)
        XCTAssertFalse(later.manifest.files.contains { $0.path == name || $0.path == kept.lastPathComponent })
        XCTAssertEqual(try Data(contentsOf: old), original)
    }

    /// A pointer 0.6.10 wrote doesn't mark a content.md.* source, and a zero time in it says that the file may be an
    /// older download, to set aside for the folder's. A new copy whose file has that very name is no such download,
    /// also after Remove Download: another device's version leaves it in place, and it goes up (B142).
    func testAReplacementUnderAnUnmarkedNameIsNotTakenForAnOlderDownload() async throws {
        let name = "content.md.notes.txt"
        for removed in [false, true] {
            let world = try makeWorld(named: name, recorded: false)
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.original))
            let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == name })
            XCTAssertNil(pointer.files[index].cacheNamedSource)
            pointer.files[index].onThisDevice = !removed

            // The other device's version is a current TextMouth's: the same source, marked, and new descriptions.
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            let other = try makeSandboxDirectory("marks-the-source")
            try FileManager.default.copyItem(at: world.original.appendingPathComponent(name), to: other.appendingPathComponent(name))
            try Data("Descriptions".utf8).write(to: other.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
            let theirs = try backup.back(up: other, bookID: bookID, source: name)
            XCTAssertEqual(theirs.manifest.files.first { $0.path == name }?.cacheNamedSource, true)

            let package = try makeSandboxDirectory("replaced-unmarked")
            let file = package.appendingPathComponent(name), edition = Data("The new edition of the notes.".utf8)
            try edition.write(to: file)
            let book = Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                            md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
            try book.makeBookInfo().saveRecord(to: package)
            try handOn(pointer, to: package)
            _ = try await world.fetch.update(package: package, to: theirs.manifestName, takesDerivedText: false, source: name)
            XCTAssertEqual(try Data(contentsOf: file), edition, removed ? "after Remove Download" : "a whole book")
            let next = try backup.back(up: package, bookID: bookID, source: name)
            XCTAssertEqual(next.manifest.files.first { $0.path == name }?.sha256, try FileDigest.sha256(of: file))
        }
    }

    /// A replacement that only changes the source name need not cost
    /// another copy. Check the installed file before retiring the old one.
    func testReplacingWithIdenticalBytesLeavesJustTheNewName() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name)
        try await world.fetch.fetch(package: world.placeholder)
        let old = world.original.appendingPathComponent(name)
        let bytes = try Data(contentsOf: old)
        let kept = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: old))
        let staged = FileImportService.stagedFileName(for: old)
        try FileManager.default.moveItem(at: old, to: world.original.appendingPathComponent(staged))
        StoreFetch.noteDeleted([name], replacedBy: staged, in: world.original)
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let next = try backup.back(up: world.original, bookID: bookID, source: staged)
        let peer = world.placeholder
        _ = try await world.fetch.update(package: peer, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(try Data(contentsOf: peer.appendingPathComponent(staged)), bytes)
        let names = try FileManager.default.contentsOfDirectory(atPath: peer.path)
        XCTAssertFalse(names.contains(name))
        XCTAssertFalse(names.contains(kept))
    }

    /// 0.6.10 can send the old name again after the new name has
    /// already been uploaded. Dropping the replacement as an ordinary
    /// deletion would leave a row pointing to a file never fetched.
    func testAnOlderNameArrivingAfterReplacementCannotRemoveTheBook() async throws {
        try await checkLateRevision(replacingWith: "book.txt")
    }

    /// The replacement's name need not be the one the importer would
    /// give the old file, even when both files have the same format.
    func testLateRevisionCannotRemoveTheRecordedNotesFile() async throws {
        try await checkLateRevision(replacingWith: "notes.txt")
    }

    /// Check the late arrival both here and after Remove Download.
    private func checkLateRevision(replacingWith newName: String) async throws {
        for away in [false, true] {
            let name = "content.md.notes.txt"
            let world = try makeWorld(named: name)
            let package = world.original
            let file = package.appendingPathComponent(newName)
            let replacement = Data("The replacement already shared.".utf8)
            try replacement.write(to: file)
            try deleteInTextMouth([name], replacedBy: newName, in: package)
            let book = Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                            md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
            try book.makeBookInfo().saveRecord(to: package)
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            let result = try backup.back(up: package, bookID: bookID, source: newName)
            try backup.markUploaded(package: package, bookID: bookID, result: result)
            if away {
                let removal = StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                _ = try await removal.removeDownload(of: package, bookID: bookID, mayDownload: true)
                try letTheDriveDownloadAgain(world)
            }

            let late = Data("Other changes made with 0.6.10.".utf8)
            let sent = try publishFromOlderVersion(1, named: name, in: world, role: "content", revision: late)
            let outcome = try await world.fetch.update(package: package, to: sent, takesDerivedText: false)
            XCTAssertFalse(outcome.changedContent)
            XCTAssertEqual(StoreFetch.isMissingFiles(package), away)
            if away { try await world.fetch.fetch(package: package) }
            XCTAssertEqual(try Data(contentsOf: file), replacement)
            let digest = SHA256.hash(data: late).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(PackageFileNames.keptDownloadPrefix + digest)), late)
            XCTAssertTrue(StoreBackup.looksChanged(package, since: try XCTUnwrap(StoreFetch.pointer(in: package))))
            let repair = try backup.back(up: package, bookID: bookID, source: newName)
            XCTAssertEqual(repair.manifest.contentPath, newName)
            XCTAssertNotEqual(repair.manifestName, sent)
            try backup.markUploaded(package: package, bookID: bookID, result: repair)
            XCTAssertFalse(StoreBackup.looksChanged(package, since: try XCTUnwrap(StoreFetch.pointer(in: package))))
        }
    }

    /// A peer can send the same disputed text with each new description
    /// after the book became an EPUB. Keep one copy with its original date.
    func testRepeatedConflictsWithAnEPUBReplacementKeepOneDownload() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name)
        let old = world.original.appendingPathComponent(name)
        let text = try Data(contentsOf: old)
        let keptName = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: old))
        let package = world.original.deletingLastPathComponent().appendingPathComponent("Revised.tmb")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("minutes.epub")
        let zip = try makeTemporaryZip(prefix: "replacement", entries: ["page.txt": Data("New edition.".utf8)])
        try FileManager.default.moveItem(at: zip, to: file)
        let bytes = try Data(contentsOf: file)
        let book = Book(id: bookID, title: "Minutes", format: .epub, filePath: file.path,
                        md5Hash: "minutes", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
        try handOn(StoreFetch.pointer(in: world.original), to: package)
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let first = try backup.back(up: package, bookID: bookID)
        try backup.markUploaded(package: package, bookID: bookID, result: first)

        let kept = package.appendingPathComponent(keptName)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for round in 1...2 {
            let sent = try publishFromOlderVersion(round, named: name, in: world, role: "content")
            let update = try await world.fetch.update(package: package, to: sent, takesDerivedText: false)
            XCTAssertFalse(update.changedContent)
            XCTAssertEqual(update.contentPath, file.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
            XCTAssertEqual(names.filter(PackageFileNames.isKeptDownload), [keptName])
            XCTAssertEqual(try Data(contentsOf: kept), text)
            if round == 1 {
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: kept.path)
            } else {
                XCTAssertEqual(StoreFetch.modified(kept), Int64(date.timeIntervalSince1970 * 1000))
            }
            let repair = try backup.back(up: package, bookID: bookID)
            XCTAssertEqual(repair.manifest.contentPath, file.lastPathComponent)
            XCTAssertFalse(repair.manifest.files.contains { $0.path == name || $0.path == keptName })
            try backup.markUploaded(package: package, bookID: bookID, result: repair)
        }
    }

    /// A device on 0.6.10 that took a replacement leaves the former file
    /// in its package and lists it beside the new one. Its name sorts
    /// first, but an updated device must open the replacement, whether it
    /// held the earlier edition or nothing (B141).
    func testAnEarlierEditionListedBesideItsReplacementIsNotTheBook() async throws {
        let name = "content.md.notes.txt", newName = "notes.txt", revised = "The second edition."
        let world = try makeWorld(named: name)
        let sent = try publishFromOlderVersion(1, named: name, in: world, role: "content", beside: [newName: revised])
        try saveRecord(naming: world.original.appendingPathComponent(name))
        let update = try await world.fetch.update(package: world.original, to: sent, takesDerivedText: false)
        XCTAssertEqual(update.contentPath, newName)
        XCTAssertTrue(update.changedContent)
        try saveRecord(naming: world.original.appendingPathComponent(newName))
        try makeBarePlaceholder(world, for: sent)
        let fetched = try await world.fetch.fetch(package: world.placeholder)
        XCTAssertEqual(fetched, newName)

        // The next version from that device lists both files again.
        let next = try publishFromOlderVersion(2, named: name, in: world, role: "content", beside: [newName: revised])
        for package in [world.original, world.placeholder] {
            let again = try await world.fetch.update(package: package, to: next, takesDerivedText: false)
            XCTAssertFalse(again.changedContent)
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(newName)), Data(revised.utf8))
            let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
            XCTAssertFalse(names.contains(name), "\(names)")
            XCTAssertFalse(names.contains(where: PackageFileNames.isKeptDownload), "\(names)")
            XCTAssertFalse(StoreFetch.isMissingFiles(package))
        }
    }

    /// Beside several book files such a name is no earlier edition: a
    /// DAISY book keeps every file it came with, from an older
    /// TextMouth and from this one (B141).
    func testAFileOfABookOfManyFilesIsNotTakenForAnEarlierEdition() async throws {
        let name = "content.md.notes.html", files = ["chapter.html": "One", name: "Two"]
        let world = try makeWorld(named: "ncc.html")
        for (path, text) in files { try Data(text.utf8).write(to: world.original.appendingPathComponent(path)) }
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let ours = try backup.back(up: world.original, bookID: bookID, source: "ncc.html").manifestName
        let theirs = try publishFromOlderVersion(1, named: "ncc.html", in: world, role: "content", beside: files)
        for sent in [ours, theirs] {
            try makeBarePlaceholder(world, for: sent)
            try await world.fetch.fetch(package: world.placeholder)
            for (path, text) in files {
                let file = world.placeholder.appendingPathComponent(path)
                XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8), path)
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    /// A book can also be replaced the other way round, notes.txt with a
    /// file named like the text cache. Its mark tells it from the late
    /// listing of a former file, so it takes the ordinary file's place,
    /// here or away. The two can also have been recorded at the same
    /// moment, so the ordinary file's bytes stay beside it (B141).
    func testAMarkedSourceTakesThePlaceOfAnOrdinaryFile() async throws {
        for away in [false, true] {
            let name = "notes.txt", newName = "content.md.notes.txt"
            let world = try makeWorld(named: name)
            let peer = world.placeholder
            try await world.fetch.fetch(package: peer)
            try saveRecord(naming: peer.appendingPathComponent(name))
            if away {
                let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
                _ = try await removal.removeDownload(of: peer, bookID: bookID, mayDownload: true)
                try letTheDriveDownloadAgain(world)
            }
            let revised = Data("The new edition.".utf8)
            let file = world.original.appendingPathComponent(newName), former = world.original.appendingPathComponent(name)
            let earlier = try Data(contentsOf: former), digest = try FileDigest.sha256(of: former)
            try revised.write(to: file)
            try deleteInTextMouth([name], replacedBy: newName, in: world.original)
            try saveRecord(naming: file)
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            let next = try backup.back(up: world.original, bookID: bookID, source: newName)

            let update = try await world.fetch.update(package: peer, to: next.manifestName, takesDerivedText: false)
            XCTAssertEqual(update.contentPath, newName)
            XCTAssertTrue(update.changedContent)
            XCTAssertEqual(StoreFetch.isMissingFiles(peer), away)
            if away { try await world.fetch.fetch(package: peer) }
            XCTAssertEqual(try Data(contentsOf: peer.appendingPathComponent(newName)), revised)
            let names = try FileManager.default.contentsOfDirectory(atPath: peer.path)
            XCTAssertFalse(names.contains(name), "\(names)")
            let kept = names.filter(PackageFileNames.isKeptDownload)
            XCTAssertEqual(kept, away ? [] : [PackageFileNames.keptDownloadPrefix + digest])
            for copy in kept { XCTAssertEqual(try Data(contentsOf: peer.appendingPathComponent(copy)), earlier) }
        }
    }

    /// An older TextMouth leaves a protected source out, so a device can
    /// have the book without its file. Once the password is removed there,
    /// the file is listed without a mark, and must still reach this device.
    /// Taken by 0.6.10, that version is passed over without a trace, so an
    /// update of the app has to look at it once more (B141).
    func testASourceAnOlderBackupFirstLeftOutReachesThisDevice() async throws {
        let name = "content.md.notes.txt", plain = Data("The notes without a password.".utf8)
        for passedOver in [false, true] {
            let world = try makeWorld(named: name, recorded: false)
            let package = world.placeholder
            try makeBarePlaceholder(world, for: try publishFromOlderVersion(1, named: name, in: world, role: nil))
            let nothing = try await world.fetch.fetch(package: package)
            XCTAssertNil(nothing)
            let sent = try publishFromOlderVersion(2, named: name, in: world, role: "content", revision: plain)
            /// What the next scan finds, for a row naming `row`.
            func look(naming row: String) -> StoreBackupLook {
                StoreBackup.look(at: package, bookID: bookID, storeID: world.fetch.storeID, recorded: sent, held: sent, source: row)
            }
            if passedOver {
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
                pointer.manifest = sent
                pointer.uploaded = sent
                try StoreFetch.write(pointer, in: package)
                XCTAssertEqual(look(naming: SyncPlaceholder.defaultContentName), .holdsAnotherVersion)
                XCTAssertEqual(look(naming: name), .holdsAnotherVersion)
                XCTAssertEqual(look(naming: "notes.txt"), .unchanged, "an ordinary book needs no such look")
                // A file put here since is this device's own, to be uploaded.
                let file = package.appendingPathComponent(name)
                try Data("A replacement made here.".utf8).write(to: file)
                XCTAssertEqual(look(naming: name), .changed)
                try FileManager.default.removeItem(at: file)
            }
            let update = try await world.fetch.update(
                package: package, to: sent, takesDerivedText: false, source: SyncPlaceholder.defaultContentName
            )
            XCTAssertEqual(update.contentPath, name)
            XCTAssertTrue(update.changedContent)
            XCTAssertTrue(StoreFetch.isMissingFiles(package))
            let fetched = try await world.fetch.fetch(package: package)
            XCTAssertEqual(fetched, name)
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(name)), plain)
            XCTAssertEqual(look(naming: name), .unchanged)
        }
    }

    /// 0.6.9 and 0.6.10 never send a replacement with such a name, and
    /// their pointers give it no time, or leave it out. Its bytes are not
    /// in the store, so it was made here: it stays the book after the
    /// upgrade and goes up, with the store's file kept beside it (B141).
    func testAReplacementAnOlderTextMouthNeverSentStaysTheBook() async throws {
        let name = "content.md.notes.txt"
        for isListed in [true, false] {
            let world = try makeWorld(named: name, recorded: false)
            try await downloadWithOlderVersion(world)
            let package = world.placeholder, file = package.appendingPathComponent(name)
            let earlier = try Data(contentsOf: file)
            let kept = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: file))
            let replacement = Data("The replacement made before the upgrade.".utf8)
            try replacement.write(to: file)
            try saveRecord(naming: file)
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
            let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == name })
            if isListed { pointer.files[index].modified = 0 } else { pointer.files.remove(at: index) }
            try StoreFetch.write(pointer, in: package)

            let sent = try publishFromOlderVersion(1, named: name, in: world, role: "content")
            let update = try await world.fetch.update(package: package, to: sent, takesDerivedText: false)
            XCTAssertFalse(update.changedContent)
            XCTAssertTrue(update.keptLocalChanges)
            XCTAssertEqual(try Data(contentsOf: file), replacement)
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(kept)), earlier)
            XCTAssertEqual(StoreBackup.look(at: package, bookID: bookID, storeID: world.fetch.storeID, recorded: sent,
                                            held: sent, source: name), .changed)
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            let next = try backup.back(up: package, bookID: bookID, source: name)
            XCTAssertEqual(next.manifest.files.first { $0.path == name }?.sha256, try FileDigest.sha256(of: file))
        }
    }

    /// The store's version can be one an older TextMouth wrote without
    /// the mark. Remove Download must not forget that the file was checked
    /// here: the next version to leave it out would take away the one
    /// digest that can bring the book back (B141).
    func testRemoveDownloadRemembersASourceAnOlderVersionListed() async throws {
        let name = "content.md.notes.txt"
        let world = try makeWorld(named: name, recorded: false)
        let package = world.placeholder, file = package.appendingPathComponent(name)
        try await world.fetch.fetch(package: package)
        try saveRecord(naming: file)
        let bytes = try Data(contentsOf: file)
        let removal = StoreRemoval(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        _ = try await removal.removeDownload(of: package, bookID: bookID, mayDownload: true)
        try letTheDriveDownloadAgain(world)

        let omitted = try publishFromOlderVersion(1, named: name, in: world, role: nil)
        _ = try await world.fetch.update(package: package, to: omitted, takesDerivedText: false)
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        let fetched = try await world.fetch.fetch(package: package)
        XCTAssertEqual(fetched, name)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    /// On a device someone went back to 0.6.9 on, that version lists the
    /// safety copies it finds as the book's own files. Their names sort
    /// before "zebra.txt", so a device taking that version of the book
    /// would open a copy of its record in place of the book (B135). The
    /// temporary file of a save it was stopped in is another such copy.
    func testSafetyCopiesAnOlderVersionCalledContentAreNotTheBook() async throws {
        let copies = ["bookInfo.json.edited-20261220T081530Z", "transcript.json.edited-20261220T081530Z-2",
                      "bookInfo.json.sb-42f471cf-2CWLTV",
                      "storeCopy.edited-" + String(repeating: "a", count: 64)]
        for own in ["zebra.txt", "bookInfo.json.edited-notes.txt"] {
            let world = try makeWorld(named: own)
            var listed = world.backup.manifest
            let entry = try XCTUnwrap(listed.files.first { $0.path == own })
            listed.files += copies.map { name in
                var copy = entry
                copy.path = name
                return copy
            }
            let bytes = try SyncFormats.encode(listed)
            let name = StoreBackup.manifestName(for: bytes)
            try world.drive.write(bytes, to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(name), replacing: false)

            // A device that has yet to download the book, and one that holds it.
            try StoreFetch.write(StorePointer(
                formatVersion: SyncFormats.currentVersion, storeID: world.fetch.storeID, bookID: bookID,
                manifest: name, uploaded: name, files: []
            ), in: world.placeholder)
            let fetched = try await world.fetch.fetch(package: world.placeholder)
            let outcome = try await world.fetch.update(package: world.original, to: name, takesDerivedText: false)

            XCTAssertEqual(fetched, own)
            XCTAssertEqual(outcome.contentPath, own)
            XCTAssertFalse(outcome.changedContent, own)
            for package in [world.placeholder, world.original] {
                let names = Set(try FileManager.default.contentsOfDirectory(atPath: package.path))
                XCTAssertTrue(names.contains(own), "\(names)")
                XCTAssertTrue(names.isDisjoint(with: copies), "\(names)")
            }
        }
    }

    /// 0.6.9 neither sends nor takes a change of a book's own file named
    /// like a kept text. What it lists of one is what it once downloaded,
    /// and never replaces the newer file of a device that was updated,
    /// here or away; nor do those bytes pass for that device's own change
    /// once it is updated itself (B135).
    func testAnOlderCopyFromAnOlderVersionNeverReplacesTheBook() async throws {
        try await checkOlderCopy(named: "content.md.edited-notes.txt", role: "other")
    }

    /// 0.6.9 and 0.6.10 both call this file content, but neither
    /// downloads a change to it while taking an update (B141).
    func testOlderDevicesCannotUndoARevisionToAContentMarkdownSource() async throws {
        try await checkOlderCopy(named: "content.md.edited.txt", role: "content")
    }

    /// The old filter for a protected book omitted the source completely.
    /// A peer that freed its own copy still needs a working download.
    func testAnOlderBackupOmittingTheSourceCannotHideTheDownload() async throws {
        try await checkOlderCopy(named: "content.md.notes.txt", role: nil)
    }

    /// Nor can one that omits a book's own file named like a kept copy. That one alone was not recovered: the book couldn't
    /// be downloaded any more on a device where it was only in the cloud (B178).
    func testAnOlderBackupOmittingAFileNamedLikeAKeptCopyCannotHideTheDownload() async throws {
        try await checkOlderCopy(named: "content.md.edited-notes.txt", role: nil)
    }

    /// A device which missed the revision sends its old bytes with
    /// new descriptions, both before and after Remove Download.
    private func checkOlderCopy(named name: String, role: String?) async throws {
        let world = try makeWorld(named: name)
        let folder = world.fetch.folder
        let backup = StoreBackup(folder: folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        let removal = StoreRemoval(folder: folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        try Book(id: bookID, title: "Notes", format: .txt, filePath: world.original.appendingPathComponent(name).path,
                 md5Hash: "notes", tmbDirectoryName: world.original.lastPathComponent).makeBookInfo().saveRecord(to: world.original)
        try await downloadWithOlderVersion(world)

        let source = world.original.appendingPathComponent(name)
        let revised = Data("Revised words".utf8)
        try revised.write(to: source)
        let newer = try backup.back(up: world.original, bookID: bookID, source: name)
        try backup.markUploaded(package: world.original, bookID: bookID, result: newer)

        // The file is here: it stays, and the next backup gives it back to every device as the book's own.
        let first = try publishFromOlderVersion(1, named: name, in: world, role: role)
        let changed = try await world.fetch.update(package: world.original, to: first, takesDerivedText: false)
        XCTAssertEqual(changed.changedPaths, [TextMouthPaths.pictureDescriptionsFileName])
        XCTAssertEqual(try Data(contentsOf: source), revised)
        XCTAssertTrue(StoreBackup.looksChanged(world.original, since: try XCTUnwrap(StoreFetch.pointer(in: world.original))))
        let again = try backup.back(up: world.original, bookID: bookID, source: name)
        XCTAssertEqual(again.manifest.contentPath, name)
        XCTAssertNotEqual(again.manifestName, first)
        XCTAssertEqual(again.manifest.files.first { $0.path == name }?.sha256, newer.manifest.files.first { $0.path == name }?.sha256)
        try backup.markUploaded(package: world.original, bookID: bookID, result: again)

        // Its download is removed: the next download brings the newer file back.
        _ = try await removal.removeDownload(of: world.original, bookID: bookID, mayDownload: true)
        try letTheDriveDownloadAgain(world)
        let second = try publishFromOlderVersion(2, named: name, in: world, role: role)
        _ = try await world.fetch.update(package: world.original, to: second, takesDerivedText: false)
        XCTAssertTrue(StoreFetch.isMissingFiles(world.original))

        // Stop after the pointer is written and before the replacement
        // arrives. The retry must still ask for the revised blob.
        let revision = try XCTUnwrap(newer.manifest.files.first { $0.path == name })
        world.drive.setNotDownloaded(revision.blob)
        do {
            try await world.fetch.fetch(package: world.original)
            XCTFail("the revised source is not available yet")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased())) }
        XCTAssertTrue(StoreFetch.isMissingFiles(world.original))
        world.drive.setNotDownloaded(revision.blob, false)
        try await world.fetch.fetch(package: world.original)
        XCTAssertEqual(try Data(contentsOf: source), revised)

        // For B141 the version named by the pointer still has stale or
        // missing bytes. Repair it for devices that have no earlier copy.
        if role != "other" {
            let restored = try XCTUnwrap(StoreFetch.pointer(in: world.original))
            XCTAssertTrue(StoreBackup.looksChanged(world.original, since: restored))
            let repair = try backup.back(up: world.original, bookID: bookID, source: name)
            XCTAssertNotEqual(repair.manifestName, second)
            XCTAssertEqual(repair.manifest.files.first { $0.path == name }?.sha256, revision.sha256)
        }

        // The other device is updated, takes a version the older one published, and then the newer file.
        let third = try publishFromOlderVersion(3, named: name, in: world, role: role)
        _ = try await world.fetch.update(package: world.placeholder, to: third, takesDerivedText: false)
        let outcome = try await world.fetch.update(package: world.placeholder, to: again.manifestName, takesDerivedText: false)
        XCTAssertFalse(outcome.keptLocalChanges)
        XCTAssertEqual(outcome.contentPath, name)
        XCTAssertTrue(outcome.changedContent)
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent(name)), revised)
    }

    /// The device that downloaded such a file with 0.6.9 is updated, and
    /// its pointer is written anew: by the backup of something changed
    /// there, or by the rest of a download that had stopped. Either way
    /// the pointer still knows the file. Forgotten, its bytes would pass
    /// for a change made there, and go out over the newer file (B135).
    func testAPointerNeverForgetsAFileAnOlderVersionDownloaded() async throws {
        let name = "content.md.edited-notes.txt"
        for backsUp in [true, false] {
            let world = try makeWorld(named: name)
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            try await downloadWithOlderVersion(world)
            if backsUp {
                try Data("descriptions".utf8).write(to: world.placeholder.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
                let theirs = try backup.back(up: world.placeholder, bookID: bookID, source: SyncPlaceholder.defaultContentName)
                XCTAssertNotEqual(theirs.manifestName, world.backup.manifestName)
                try backup.markUploaded(package: world.placeholder, bookID: bookID, result: theirs)
            } else {
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
                pointer.manifest = try publishFromOlderVersion(1, named: name, in: world)
                let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == TextMouthPaths.contentIndexFileName })
                pointer.files[index].onThisDevice = false
                try FileManager.default.removeItem(at: world.placeholder.appendingPathComponent(TextMouthPaths.contentIndexFileName))
                try StoreFetch.write(pointer, in: world.placeholder)
                let reported = ProgressLog()
                try await world.fetch.fetch(package: world.placeholder) { files, bytes, _, _ in reported.add(files, bytes) }
                XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
                XCTAssertEqual(reported.files.last, 3, "the record, the index and the descriptions, not the file left out")
            }

            let revised = Data("Revised words".utf8)
            try revised.write(to: world.original.appendingPathComponent(name))
            let newer = try backup.back(up: world.original, bookID: bookID, source: name)
            let outcome = try await world.fetch.update(package: world.placeholder, to: newer.manifestName, takesDerivedText: false)
            XCTAssertFalse(outcome.keptLocalChanges, backsUp ? "after a backup" : "after a download")
            XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent(name)), revised)
        }
    }

    /// Even a full download of an old backup must leave a deleted copy
    /// deleted. A local copy at the same path must survive unchanged.
    func testKeptCopiesStayLocalAcrossBackupAndLegacyDownload() async throws {
        let world = try makeWorld()
        let names = ["content.md.edited-1", "transcript.json.edited-2", "bookInfo.json.edited-3",
                     "contentIndex.json.edited-4", "storeCopy.edited-" + String(repeating: "a", count: 64)]
        var legacy = world.backup.manifest
        let blob = try XCTUnwrap(legacy.files.first { $0.path == "book.txt" })
        for name in names {
            try Data("local".utf8).write(to: world.original.appendingPathComponent(name))
            XCTAssertFalse(StoreBackup.travels(name), name)
            var entry = blob
            entry.path = name
            entry.role = "other"
            legacy.files.append(entry)
        }
        let paths = try StoreBackup.files(of: world.original).map(\.path)
        XCTAssertTrue(Set(paths).isDisjoint(with: names), "\(paths)")
        XCTAssertTrue(paths.contains("book.txt"))
        let bytes = try SyncFormats.encode(legacy)
        let key = StoreBackup.manifestName(for: bytes)
        try world.drive.write(bytes, to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(key), replacing: false)
        let pointer = StoreFetch.placeholderPointer(storeID: world.fetch.storeID, manifestName: key, manifest: legacy)
        try StoreFetch.write(pointer, in: world.placeholder)
        let local = world.placeholder.appendingPathComponent("content.md.edited-1")
        try Data("my version".utf8).write(to: local)
        try await world.fetch.fetch(package: world.placeholder)
        XCTAssertEqual(try Data(contentsOf: local), Data("my version".utf8))
        try FileManager.default.removeItem(at: local)
        try await world.fetch.fetch(package: world.placeholder)
        for name in names {
            XCTAssertFalse(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent(name).path), name)
        }
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertTrue(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent("book.txt").path))
    }

    /// An earlier version recorded this copy in a real manifest. Finishing
    /// that upload must leave the book whole, even after deleting the copy.
    func testLegacyKeptTextDoesNotForceADownloadBackupOrRemoval() async throws {
        let world = try makeWorld()
        let package = world.original
        let name = "content.md.edited-20261024T123012Z"
        let copy = package.appendingPathComponent(name)
        try FileManager.default.copyItem(at: package.appendingPathComponent("book.txt"), to: copy)
        var old = world.backup
        var entry = try XCTUnwrap(old.manifest.files.first { $0.path == "book.txt" })
        entry.path = name
        entry.role = "other"
        old.manifest.files.append(entry)
        let bytes = try SyncFormats.encode(old.manifest)
        old.manifestName = StoreBackup.manifestName(for: bytes)
        try world.drive.write(bytes, to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(old.manifestName), replacing: false)
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
        try backup.markUploaded(package: package, bookID: bookID, result: old)
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(StoreFetch.bytesToFetch(package), 0)
        let same = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(same.manifestName, old.manifestName)
        XCTAssertEqual(same.bytesCopied, 0)

        // The new manifest omits an identical local copy. It must survive.
        let outcome = try await world.fetch.update(package: package, to: world.backup.manifestName, takesDerivedText: true)
        XCTAssertTrue(outcome.changedPaths.isEmpty)
        XCTAssertEqual(try Data(contentsOf: copy), Data("the book's text, long enough to matter".utf8))
        try FileManager.default.removeItem(at: copy)
        _ = try await world.fetch.update(package: package, to: old.manifestName, takesDerivedText: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
    }

    /// A placeholder is missing files, and says how many bytes a fetch needs.
    func testAPlaceholderIsMissingFilesAndKnowsItsSize() throws {
        let world = try makeWorld()
        XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertEqual(StoreFetch.bytesToFetch(world.placeholder), world.backup.manifest.files.reduce(0) { $0 + $1.size })
        XCTAssertFalse(StoreFetch.isMissingFiles(world.original.deletingLastPathComponent()), "a folder without a pointer is whole")
    }

    /// A fetch brings in every file, byte for byte, and keeps the device's own record.
    func testFetchBringsTheBookAndKeepsTheRecord() async throws {
        let world = try makeWorld()
        let reported = ProgressLog()
        let contentPath = try await world.fetch.fetch(package: world.placeholder) { files, bytes, _, _ in reported.add(files, bytes) }
        XCTAssertEqual(contentPath, "book.txt", "the content file keeps the name it had where it was backed up")
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent("book.txt")), try Data(contentsOf: world.original.appendingPathComponent("book.txt")))
        XCTAssertEqual(try String(contentsOf: world.placeholder.appendingPathComponent("bookInfo.json"), encoding: .utf8), "{\"title\":\"Mine\"}", "the device's own record")
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertEqual(reported.files.last, 3)
        XCTAssertEqual(reported.files, reported.files.sorted(), "progress only goes up")
        XCTAssertEqual(StoreFetch.bytesToFetch(world.placeholder), 0)
    }

    /// A blob that doesn't match its name is refused and never reaches the package.
    func testADamagedBlobIsRefused() async throws {
        let world = try makeWorld()
        let text = try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" })
        let blob = world.fetch.folder.bookFolder(bookID).appendingPathComponent(text.blob)
        try world.drive.write(Data("tampered, and a different size".utf8), to: blob, replacing: true)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("a damaged blob")
        } catch { XCTAssertEqual(error as? SyncProblem, .damaged(file: text.blob)) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent("book.txt").path))
    }

    // MARK: - A damaged reading (B275)

    /// The files that a device reads from the book's own, and can read again.
    private let readings = [TextMouthPaths.contentMarkdownFileName, TextMouthPaths.contentIndexFileName]

    /// Damages the copy in the sync folder of the file `name` of `world`'s book, in each way a copy can be: cut short,
    /// emptied, or altered at its full length.
    private func damage(_ name: String, in world: World, how: Int = 0) throws {
        let entry = try XCTUnwrap(world.backup.manifest.files.first { $0.path == name }, name)
        let blob = world.fetch.folder.bookFolder(bookID).appendingPathComponent(entry.blob)
        let whole = try Data(contentsOf: blob)
        try world.drive.write([whole.prefix(whole.count / 2), Data(), Data(repeating: 0x21, count: whole.count)][how], to: blob, replacing: true)
    }

    /// The text and the index that a device reads from the book's own file are no part of the book: with their copies
    /// damaged for good, the book comes all the same, whole but for them, and has nothing to send. What this device then
    /// reads goes up with its next change, and the book is whole in the folder again (B275).
    func testADamagedReadingDoesNotKeepTheBookAway() async throws {
        for damaged in [[readings[0]], [readings[1]], readings] {
            for how in 0..<3 {
                let world = try makeWorld(beside: [readings[0]: "What the other device read.", "descriptions.json": "{}"])
                for name in damaged { try damage(name, in: world, how: how) }
                let reported = ProgressLog()
                let opens = try await world.fetch.fetch(package: world.placeholder) { files, bytes, _, _ in reported.add(files, bytes) }
                XCTAssertEqual(opens, "book.txt")
                XCTAssertEqual(try Data(contentsOf: file(of: world)), try Data(contentsOf: world.original.appendingPathComponent("book.txt")))
                XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder), "the book would be downloaded for ever")
                XCTAssertEqual(StoreFetch.bytesToFetch(world.placeholder), 0)
                XCTAssertEqual(reported.files.last, world.backup.manifest.files.count, "the progress ends short of its total")
                for name in readings {
                    let isHere = FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent(name).path)
                    XCTAssertEqual(isHere, !damaged.contains(name), "\(name), with \(damaged) damaged")
                }
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [])

                let backup = backup(of: world)
                func look() -> StoreBackupLook {
                    StoreBackup.look(
                        at: world.placeholder, bookID: bookID, storeID: world.fetch.storeID, recorded: world.backup.manifestName,
                        held: world.backup.manifestName, source: "book.txt"
                    )
                }
                XCTAssertEqual(look(), .unchanged)
                for name in damaged { try Data("read here".utf8).write(to: world.placeholder.appendingPathComponent(name)) }
                XCTAssertEqual(look(), .unchanged, "a reading of its own is no change to send")
                try Data("{\"pictures\":1}".utf8).write(to: world.placeholder.appendingPathComponent("descriptions.json"))
                let next = try backup.back(up: world.placeholder, bookID: bookID, source: "book.txt")
                for entry in next.manifest.files {
                    let blob = world.fetch.folder.bookFolder(bookID).appendingPathComponent(entry.blob)
                    XCTAssertEqual(try FileDigest.sha256(of: blob), entry.sha256, entry.path)
                }
            }
        }
    }

    /// Whatever can't be read again from the book's own file still stops the download: the book, what was made for it, and
    /// the text that a person edited, which travels in a file of its own.
    func testOnlyADamagedReadingIsLeftOut() async throws {
        for name in ["book.txt", "descriptions.json", EditedTextTravel.fileName, TextMouthPaths.transcriptFileName] {
            let world = try makeWorld(beside: [
                "descriptions.json": "{}", EditedTextTravel.fileName: "{ }", TextMouthPaths.transcriptFileName: "{  }"
            ])
            try damage(name, in: world)
            do {
                try await world.fetch.fetch(package: world.placeholder)
                XCTFail(name)
            } catch SyncProblem.damaged {}
            XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder), name)
        }
    }

    /// After Remove Download the index of the files that were here stays, and nothing in an audiobook tells it from one of
    /// the files that come. So it goes when theirs is damaged, and the older text stays: it holds the words that the places
    /// saved here are found by (B275).
    func testAnIndexOfEarlierFilesDoesNotStayForADamagedOne() async throws {
        let world = try makeWorld(beside: [readings[0]: "What the other device read."])
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        for name in readings {
            let url = world.placeholder.appendingPathComponent(name)
            try Data("of the files that were here before".utf8).write(to: url)
            let entry = try XCTUnwrap(pointer.files.firstIndex { $0.path == name })
            pointer.files[entry].sha256 = try FileDigest.sha256(of: url)
            pointer.files[entry].onThisDevice = true
            try damage(name, in: world)
        }
        try StoreFetch.write(pointer, in: world.placeholder)
        try await world.fetch.fetch(package: world.placeholder)
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertFalse(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent(readings[1]).path))
        XCTAssertEqual(
            try String(contentsOf: world.placeholder.appendingPathComponent(readings[0]), encoding: .utf8), "of the files that were here before"
        )
    }

    /// The record of a book whose text was changed with Edit Text, and has the digest `digest` since; nil for no change.
    private func record(ofEdit digest: String?) throws -> String {
        let folder = try makeSandboxDirectory("store-fetch-record")
        let edit = digest.map { EditedText(cacheDigest: $0, takenAt: Date(timeIntervalSince1970: 1_700_000_000)) }
        try BookInfo(state: BookState(editedText: edit)).save(to: folder)
        return try String(contentsOf: TextMouthPaths.bookInfoPath(in: folder), encoding: .utf8)
    }

    /// Before 0.6.10 a text that a person had changed went up as the book's text alone, which a device reads for itself: its
    /// first reading put the book's own text in its place, and sent that. Now the change travels on in a file of its own,
    /// with its time, and goes up with it. A text without a change, or read again since the change, brings none, and what
    /// a version brings already stays as it came.
    func testAnEditSentInTheTextAloneTravelsOn() async throws {
        let text = "What a person made of the book."
        let digest = FingerprintHasher.md5.digestOfData(Data(text.utf8)), name = TextMouthPaths.bookInfoFileName
        let brought = EditedTextEnvelope(takenAt: Date(timeIntervalSince1970: 1_700_000_000), digest: digest, text: text)
        let cases: [(beside: [String: String], isDamaged: Bool, brings: EditedTextEnvelope?)] = [
            ([name: try record(ofEdit: digest)], false, brought),
            ([name: try record(ofEdit: digest)], true, nil),
            ([name: try record(ofEdit: "another text")], false, nil),
            ([name: try record(ofEdit: nil)], false, nil),
            ([name: "no record"], false, nil),
            ([name: try record(ofEdit: digest), EditedTextTravel.fileName: "{}"], false, nil),
            ([name: try record(ofEdit: digest), TextMouthPaths.transcriptFileName: "{}"], false, nil)
        ]
        for (number, item) in cases.enumerated() {
            let world = try makeWorld(beside: item.beside.merging([readings[0]: text]) { given, _ in given })
            if item.isDamaged { try damage(readings[0], in: world) }
            try await world.fetch.fetch(package: world.placeholder)
            try await world.fetch.bringEditInTextAlone(in: world.placeholder)
            XCTAssertEqual(EditedTextTravel.read(in: world.placeholder), item.brings, "case \(number)")
            let look = StoreBackup.look(
                at: world.placeholder, bookID: bookID, storeID: world.fetch.storeID, recorded: world.backup.manifestName,
                held: world.backup.manifestName, source: "book.txt"
            )
            XCTAssertEqual(look == .unchanged, item.brings == nil, "case \(number): what goes up")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [], "case \(number)")
        }
    }

    /// The file and the edit it supplies must agree byte for byte.
    /// Expand the listener's chosen number only when reading the book.
    func testFetchedEquationEditTravelsWithItsOwnNumber() async throws {
        let term = Equation.token("x", "mi")
        let data = Data(term.mathML.utf8).base64EncodedString()
        let text = "\u{FEFF}Cafe\u{301} x<!-- math: 37 -->.\r\n\r\n<!-- math 37: \(data) -->\r\nAgain x<!-- math: 37 -->."
        let bytes = Data(text.utf8)
        let digest = FingerprintHasher.md5.digestOfData(bytes)
        let world = try makeWorld(beside: [
            TextMouthPaths.bookInfoFileName: try record(ofEdit: digest),
            TextMouthPaths.contentMarkdownFileName: text
        ])
        try await world.fetch.fetch(package: world.placeholder)
        try await world.fetch.bringEditInTextAlone(in: world.placeholder)
        let saved = try XCTUnwrap(EditedTextTravel.read(in: world.placeholder))
        let cache = TextMouthPaths.contentMarkdownPath(in: world.placeholder)
        XCTAssertEqual(saved.digest, digest)
        XCTAssertEqual(saved.text.map { Data($0.utf8) }, bytes)
        XCTAssertEqual(try Data(contentsOf: cache), bytes)
        let working = try ContentMarkdown.cacheText(from: bytes, at: cache, tables: nil)
        let page = try MarkdownDocParser.parseChapterWithStructure(markdown: working)
        XCTAssertEqual(page.structure.equations.count, 2)
    }

    /// A damaged text that a person had changed on the other device isn't left out without a word, unless the change
    /// travels in a file of its own or in the transcript. Its record tells, and one that is damaged too counts as a change.
    func testALostEditIsNotLeftOutSilently() async throws {
        let edited = try record(ofEdit: "edited"), untouched = try record(ofEdit: nil)
        let name = TextMouthPaths.bookInfoFileName
        let cases: [(beside: [String: String], damaged: [String], misses: Bool)] = [
            ([name: edited], [readings[0]], true),
            ([name: edited], readings, true),
            ([name: edited], [readings[1]], false),
            ([name: edited], [], false),
            ([name: untouched], [readings[0]], false),
            ([name: untouched], [readings[0], name], true),
            ([name: "no record"], [readings[0]], true),
            ([name: edited, EditedTextTravel.fileName: "{}"], [readings[0]], false),
            ([name: edited, TextMouthPaths.transcriptFileName: "{}"], [readings[0]], false)
        ]
        for (number, item) in cases.enumerated() {
            let world = try makeWorld(beside: item.beside.merging([readings[0]: "What the other device read."]) { given, _ in given })
            for name in item.damaged { try damage(name, in: world) }
            try await world.fetch.fetch(package: world.placeholder)
            let misses = try await world.fetch.missesEditedText(in: world.placeholder)
            XCTAssertEqual(misses, item.misses, "case \(number)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [], "case \(number)")
        }
    }

    /// A download takes a file's place only once it is on the disk (B174): one that can't be put there leaves the file
    /// that was here.
    func testAFileNotOnTheDiskReplacesNothing() throws {
        let sandbox = try makeSandboxDirectory("store-flush")
        let package = sandbox.appendingPathComponent("A.tmb", isDirectory: true), staged = sandbox.appendingPathComponent("staged")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("book.txt")
        try Data("old".utf8).write(to: file)
        try Data("new".utf8).write(to: staged)
        XCTAssertEqual(chmod(staged.path, 0o000), 0)
        XCTAssertThrowsError(try StoreFetch.moveIn(staged, to: "book.txt", in: package))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "old")

        // One nobody may write to, as the copy of a locked book is, takes its place.
        XCTAssertEqual(chmod(staged.path, 0o444), 0)
        try StoreFetch.moveIn(staged, to: "book.txt", in: package)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new")
    }

    /// A folder can be a link even when the destination is absent. A
    /// checked download belongs inside the package, including on retry.
    func testADownloadCannotInstallThroughALinkedSubfolder() throws {
        let root = try makeSandboxDirectory("store-linked-folder")
        let package = root.appendingPathComponent("Book.tmb", isDirectory: true)
        let other = root.appendingPathComponent("Other", isDirectory: true)
        let link = package.appendingPathComponent("Chapitres", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        let staged = root.appendingPathComponent("new")
        let text = Data("Été".utf8)
        try text.write(to: staged)
        let path = "Chapitres/été.txt"
        XCTAssertThrowsError(try StoreFetch.moveIn(staged, to: path, in: package)) { error in
            XCTAssertEqual(error as? BookCloudError, .provider(SyncWording.fetchUnreadableLocal("été.txt")))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: staged), text)

        // A missing ordinary directory still gets made for a retry.
        try FileManager.default.removeItem(at: link)
        try StoreFetch.moveIn(staged, to: path, in: package)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(path)), text)
    }

    /// The pointer is the first file a resumable fetch can change. A
    /// package reached through a link cannot lend that file to a download.
    func testAFetchDoesNotWriteAPointerThroughAPackageLink() async throws {
        let world = try makeWorld()
        let package = world.placeholder
        let link = package.deletingLastPathComponent().appendingPathComponent("Linked.tmb", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: package)
        let pointer = package.appendingPathComponent(StorePointer.fileName)
        let before = try Data(contentsOf: pointer)
        do {
            try await world.fetch.fetch(package: link)
            XCTFail("The linked package was used for a download")
        } catch {
            XCTAssertEqual(error as? BookCloudError, .provider(SyncWording.fetchUnreadableLocal(StorePointer.fileName)))
        }
        XCTAssertEqual(try Data(contentsOf: pointer), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(of: world).path))
    }

    /// A file from a CD was read-only in the library too, and no new version could take its place (B340). Now one does,
    /// whichever of the two is read-only, with the old file's tags, and can be replaced in its turn.
    func testANewVersionTakesAReadOnlyFilesPlace() throws {
        for (old, new) in [(0o444, 0o644), (0o555, 0o644), (0o644, 0o444), (0o444, 0o444)] as [(mode_t, mode_t)] {
            let package = try makeSandboxDirectory("store-read-only"), told = String(old, radix: 8) + " by " + String(new, radix: 8)
            let file = package.appendingPathComponent("book.txt"), staged = package.appendingPathComponent("staged")
            try Data("old".utf8).write(to: file)
            try Data("new".utf8).write(to: staged)
            // The system keeps the Finder's tags as it keeps this.
            let tag = KeptCopyNote(path: "book.txt", version: "a tag")
            tag.write(on: file)
            XCTAssertEqual(chmod(file.path, old), 0)
            XCTAssertEqual(chmod(staged.path, new), 0)

            XCTAssertNoThrow(try StoreFetch.moveIn(staged, to: "book.txt", in: package), told)

            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new", told)
            XCTAssertEqual(KeptCopyNote(on: file), tag, told)
            XCTAssertTrue(FileManager.default.isWritableFile(atPath: file.path), told)
        }
    }

    /// An empty leftover can have another name outside the package. Keep
    /// that name read-only and keep the tags on the installed copy too.
    func testReplacingAReadOnlyHardLinkLeavesItsOtherNameReadOnly() throws {
        let root = try makeSandboxDirectory("store-linked-file")
        let package = root.appendingPathComponent("Book.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let other = root.appendingPathComponent("Other.txt"), file = package.appendingPathComponent("book.txt")
        let staged = root.appendingPathComponent("staged")
        try Data().write(to: other)
        let tag = KeptCopyNote(path: "book.txt", version: "a tag")
        tag.write(on: other)
        try FileManager.default.linkItem(at: other, to: file)
        XCTAssertEqual(chmod(other.path, 0o444), 0)
        defer { _ = chmod(other.path, 0o600) }
        try Data("new".utf8).write(to: staged)

        try StoreFetch.moveIn(staged, to: "book.txt", in: package)

        let attributes = try FileManager.default.attributesOfItem(atPath: other.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o444)
        XCTAssertTrue(try Data(contentsOf: other).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("new".utf8))
        XCTAssertEqual(KeptCopyNote(on: file), tag)
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: file.path))
    }

    /// The copy of a read-only file that stays beside a new version is noted with its old name, as any other is (FU104). So is
    /// one that an earlier version made, which could put no note on it.
    func testAKeptCopyOfAReadOnlyFileHasItsNote() throws {
        let world = try makeWorld()
        let file = world.original.appendingPathComponent("book.txt"), digest = try FileDigest.sha256(of: file)
        let copy = world.original.appendingPathComponent(PackageFileNames.keptDownloadPrefix + digest)
        try FileManager.default.createDirectory(at: world.fetch.staging, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(file.path, 0o444), 0)
        let note = KeptCopyNote(path: "book.txt", version: "manifest-1")

        try world.fetch.keep(file, digest: digest, as: note, in: world.original)
        XCTAssertEqual(KeptCopyNote(on: copy), note)

        try FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: file, to: copy)
        try world.fetch.keep(file, digest: digest, as: note, in: world.original)
        XCTAssertEqual(KeptCopyNote(on: copy), note)
    }

    // MARK: - What a power cut leaves (B174)

    /// Changes that a person can make to a file of `PowerCut.whole` and that look most like what a power cut leaves: the
    /// end taken off, though not where a block ends; silence in a part of it, though not in whole blocks; and another
    /// edition, shorter than the first.
    private let changesMadeHere = [
        PowerCut.whole.prefix(8_000),
        PowerCut.whole.prefix(5_000) + Data(count: 7_000) + PowerCut.whole.dropFirst(12_000),
        Data("The first edition, which was shorter.".utf8)
    ]

    /// Changes that end just where a power cut would end the file, or hold a block of silence in all its length, and yet
    /// aren't what it leaves: other bytes differ too.
    private let changesThatOnlyTheCopyTells = [
        Data("Another edition. ".utf8) + PowerCut.whole.prefix(8_192 - 17),
        PowerCut.whole.prefix(3_000) + Data(count: 6_000) + PowerCut.whole.dropFirst(9_000)
    ]

    /// The backup of the device that holds the placeholder of `world`.
    private func backup(of world: World) -> StoreBackup {
        StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
    }

    /// The book's file in the package that `world` downloads into.
    private func file(of world: World) -> URL { world.placeholder.appendingPathComponent("book.txt") }

    /// The digest of the book's file in the version that this device would send now.
    private func digestToSend(from world: World) throws -> String? {
        try backup(of: world).back(up: world.placeholder, bookID: bookID).manifest.files.first { $0.path == "book.txt" }?.sha256
    }

    /// Compare a file left behind with no owner read bit before deciding
    /// whether the download may replace it. A local save must win (B127).
    func testAnUnreadableLeftoverCanStillBeCheckedForAnEdit() async throws {
        let world = try makeWorld()
        let local = file(of: world)
        let edit = Data("My later edition".utf8)
        try edit.write(to: local)
        XCTAssertEqual(chmod(local.path, 0o200), 0)
        defer { _ = chmod(local.path, 0o600) }
        try await world.fetch.fetch(package: world.placeholder)
        XCTAssertEqual(try Data(contentsOf: local), edit)
        XCTAssertEqual(try digestToSend(from: world), try FileDigest.sha256(of: local))
    }

    /// A hard link could be someone else's original. Do not change
    /// its permissions in an attempt to read our copy.
    func testADownloadNeverChangesThePermissionsOfAnotherLink() async throws {
        let world = try makeWorld()
        let other = world.placeholder.deletingLastPathComponent().appendingPathComponent("Private.txt")
        try Data("My other copy".utf8).write(to: other)
        try FileManager.default.linkItem(at: other, to: file(of: world))
        XCTAssertEqual(chmod(other.path, 0o200), 0)
        defer { _ = chmod(other.path, 0o600) }
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("the unreadable file was used")
        } catch {
            XCTAssertEqual(error as? BookCloudError, .provider(SyncWording.fetchUnreadableLocal("book.txt")))
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: other.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o200)
    }

    /// Another file can have that name. Leave it and the unfinished
    /// pointer alone, and say which file kept the download from finishing.
    func testAnUnreadableDestinationIsNamedAndLeftInPlace() async throws {
        let world = try makeWorld()
        let local = file(of: world)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: false)
        let inside = local.appendingPathComponent("Notes")
        try Data("Keep me".utf8).write(to: inside)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("the folder holding the notes was taken for an old download")
        } catch {
            XCTAssertEqual(StoreBookStorage.cloudError(for: error) as? BookCloudError, .provider(
                "TextMouth couldn't read “book.txt” on this device. It kept the file to protect your changes."
            ))
        }
        XCTAssertEqual(try Data(contentsOf: inside), Data("Keep me".utf8))
        let entry = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder)?.files.first { $0.path == "book.txt" })
        XCTAssertFalse(entry.onThisDevice)
    }

    /// A power cut strikes a download whose file had just taken its place, which the pointer doesn't say yet. What is
    /// left isn't a change made here, so the download that goes on replaces it. A person's change stays, and goes up.
    func testADownloadGoesOnOverWhatAPowerCutLeft() async throws {
        for cut in PowerCut.allCases {
            let world = try makeWorld(content: PowerCut.whole)
            try cut.left.write(to: file(of: world))
            try await world.fetch.fetch(package: world.placeholder)
            XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.whole, "\(cut)")
            XCTAssertEqual(try digestToSend(from: world), world.backup.manifest.files.first { $0.path == "book.txt" }?.sha256, "\(cut)")
        }
        for change in changesMadeHere {
            let world = try makeWorld(content: PowerCut.whole)
            try change.write(to: file(of: world))
            // It is told by itself, so the download goes on without the copy.
            world.drive.setNotDownloaded(try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" }).blob)
            try await world.fetch.fetch(package: world.placeholder)
            XCTAssertEqual(try Data(contentsOf: file(of: world)), change)
            XCTAssertEqual(try digestToSend(from: world), try FileDigest.sha256(of: file(of: world)))
        }
        // A removal that stopped left the book here, and it was saved since: a change, even one that ends just where a
        // power cut would end it. A file of nothing never is one.
        for (cut, stays) in [(PowerCut.cutShort, true), (.emptied, false)] {
            let world = try makeWorld(content: PowerCut.whole)
            try await world.fetch.fetch(package: world.placeholder)
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
            for index in pointer.files.indices { pointer.files[index].onThisDevice = false }
            try StoreFetch.write(pointer, in: world.placeholder)
            try cut.left.write(to: file(of: world))
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: file(of: world).path)
            try await world.fetch.fetch(package: world.placeholder)
            XCTAssertEqual(try Data(contentsOf: file(of: world)), stays ? cut.left : PowerCut.whole, "\(cut)")
        }
        // Nor is one kept beside the download, though an older TextMouth has sent just such a file.
        for cut in PowerCut.toNothing {
            let world = try makeWorld(content: PowerCut.whole)
            try cut.left.write(to: file(of: world))
            let blob = SyncNames.blobName(sha256: try FileDigest.sha256(of: file(of: world)), pathExtension: "txt")
            try world.drive.write(cut.left, to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(blob), replacing: false)
            try await world.fetch.fetch(package: world.placeholder)
            XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.whole, "\(cut)")
            XCTAssertEqual(try keptDownloads(in: world.placeholder), [], "\(cut)")
        }
    }

    /// The copies that a download or an update kept in `package`.
    private func keptDownloads(in package: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: package.path).filter(PackageFileNames.isKeptDownload)
    }

    /// A power cut empties the book's own file before another device's version comes. Where the old name or the new one is
    /// reserved, the bytes that differ are kept (B141), but here there are none to keep, and none to wait for. A file
    /// that the version leaves alone comes back with the next download, also where 0.6.10 wrote the pointer.
    func testAnUpdateNeitherKeepsNorWaitsForAFileThatHoldsNothing() async throws {
        let reserved = "content.md.notes.txt", edition = Data("The second edition of the notes.".utf8)
        let versions = [(reserved, reserved, edition, false), (reserved, "notes.txt", edition, false), ("notes.txt", reserved, edition, false),
                        (reserved, reserved, PowerCut.whole, false), (reserved, reserved, PowerCut.whole, true)]
        for (old, new, text, isOlderPointer) in versions {
            for cut in PowerCut.toNothing {
                let world = try makeWorld(named: old, content: PowerCut.whole), told = "\(old) to \(new), \(text.count), \(isOlderPointer), \(cut)"
                if isOlderPointer { try await downloadWithOlderVersion(world) } else { try await world.fetch.fetch(package: world.placeholder) }
                try cut.strike(world.placeholder.appendingPathComponent(old))

                try deleteInTextMouth([old], replacedBy: new, in: world.original)
                try text.write(to: world.original.appendingPathComponent(new))
                try Data("Descriptions".utf8).write(to: world.original.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
                let next = try backup(of: world).back(up: world.original, bookID: bookID, source: new)
                let outcome = try await world.fetch.update(package: world.placeholder, to: next.manifestName, takesDerivedText: false, source: old)
                XCTAssertFalse(outcome.keptLocalChanges, told)

                let place = world.placeholder.appendingPathComponent(new)
                if text == PowerCut.whole {
                    XCTAssertEqual(try Data(contentsOf: place), cut.left, told)
                    XCTAssertThrowsError(try backup(of: world).back(up: world.placeholder, bookID: bookID, source: new), told)
                    try await world.fetch.fetch(package: world.placeholder)
                }
                XCTAssertEqual(try Data(contentsOf: place), text, told)
                XCTAssertEqual(try keptDownloads(in: world.placeholder), [], told)
                XCTAssertEqual(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent(old).path), old == new, told)
                XCTAssertEqual(try backup(of: world).back(up: world.placeholder, bookID: bookID, source: new).manifestName, next.manifestName, told)
            }
        }
    }

    /// Before a backup, a file that a power cut cut short, or left zeros in, is replaced by the store's copy, so nothing
    /// of it goes up. A change made here isn't, whatever its date and size, and goes up.
    func testWhatAPowerCutLeftIsReplacedBeforeTheBackup() async throws {
        for cut in PowerCut.toAPart {
            let world = try makeWorld(content: PowerCut.whole)
            try await world.fetch.fetch(package: world.placeholder)
            try cut.strike(file(of: world))
            XCTAssertTrue(StoreBackup.looksChanged(world.placeholder, since: try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))), "\(cut)")
            try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: { _ in true }, mayReplace: { true })
            XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.whole, "\(cut)")
            XCTAssertFalse(StoreBackup.looksChanged(world.placeholder, since: try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))), "\(cut)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [])
        }
        // An older date, as a file copied here with its own has. Nearly every change is told without a download.
        for (change, needsCopy) in changesMadeHere.map({ ($0, false) }) + changesThatOnlyTheCopyTells.map({ ($0, true) }) {
            let world = try makeWorld(content: PowerCut.whole)
            try await world.fetch.fetch(package: world.placeholder)
            try change.write(to: file(of: world))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: file(of: world).path)
            let mayFetch: @Sendable (Int64) -> Bool = { _ in
                XCTAssertTrue(needsCopy, "a change that shows no lost block was compared")
                return true
            }
            try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: mayFetch, mayReplace: { true })
            XCTAssertEqual(try Data(contentsOf: file(of: world)), change)
            XCTAssertEqual(try digestToSend(from: world), try FileDigest.sha256(of: file(of: world)))
        }
    }

    /// Only a doubtful file asks for the store's copy. One saved since the book came here is a change, even where it is
    /// cut off just as a power cut would leave it, and so is one that grew, or that Replace Existing put here; one with
    /// the same bytes and another date is no change at all, whatever silence it holds by right.
    func testOnlyADoubtfulFileIsCompared() async throws {
        let compare = { (world: World) in
            try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: { _ in XCTFail("nothing is doubtful"); return false }, mayReplace: { true })
        }
        for silence in [PowerCut.zeroBlock, .zeros] {
            let world = try makeWorld(content: silence.left)
            try await world.fetch.fetch(package: world.placeholder)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: file(of: world).path)
            try await compare(world)
        }

        let world = try makeWorld(content: PowerCut.whole)
        try await world.fetch.fetch(package: world.placeholder)
        // The note ends where a block does.
        try (PowerCut.whole + Data(repeating: 46, count: 16_384 - PowerCut.whole.count)).write(to: file(of: world))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: file(of: world).path)
        try await compare(world)

        try PowerCut.cutShort.left.write(to: file(of: world))
        // The pointer can be written later still, as when another file of the book comes.
        let pointer = world.placeholder.appendingPathComponent(StorePointer.fileName)
        for (url, seconds) in [(file(of: world), 60.0), (pointer, 120)] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(seconds)], ofItemAtPath: url.path)
        }
        try await compare(world)
        XCTAssertEqual(try digestToSend(from: world), try FileDigest.sha256(of: file(of: world)))

        try StoreFetch.carryPointer(StoreFetch.pointer(in: world.placeholder), to: world.placeholder)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: file(of: world).path)
        try await compare(world)
    }

    /// A doubtful file that can't be compared now waits: offline, on a network that nothing downloads on, and while the
    /// book is in use. It stays as it is, and so does the pointer, so the next sync looks again.
    func testADoubtfulFileWaitsUntilItCanBeCompared() async throws {
        let world = try makeWorld(content: PowerCut.whole)
        try await world.fetch.fetch(package: world.placeholder)
        try PowerCut.cutShort.strike(file(of: world))
        let pointer = StoreFetch.pointer(in: world.placeholder)
        let blob = try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" }).blob
        for (isOffline, mayFetch, isFree) in [(true, true, true), (false, false, true), (false, true, false)] {
            world.drive.setOffline(isOffline)
            world.drive.setNotDownloaded(blob, isOffline)
            do {
                try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: { _ in mayFetch }, mayReplace: { isFree })
                XCTFail("a doubtful file was settled: offline \(isOffline), may fetch \(mayFetch), free \(isFree)")
            } catch { XCTAssertTrue(error is StoreFetch.UpdateDeferred, "\(error)") }
            XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.cutShort.left)
            XCTAssertEqual(StoreFetch.pointer(in: world.placeholder), pointer)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [])
        }
    }

    /// A file saved while its copy came to be compared is a change, though it was cut short before: one with a later date,
    /// and one with an older date that ends where no power cut ends a file.
    func testAFileSavedWhileItsCopyCameIsAChange() async throws {
        for (length, later) in [(4_096, 60.0), (5_000, -60)] {
            let world = try makeWorld(content: PowerCut.whole), file = file(of: world), change = PowerCut.whole.prefix(length)
            try await world.fetch.fetch(package: world.placeholder)
            try PowerCut.cutShort.strike(file)
            try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: { _ in true }, mayReplace: {
                (try? change.write(to: file)) != nil
                    && (try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: later)], ofItemAtPath: file.path)) != nil
            })
            XCTAssertEqual(try Data(contentsOf: file), change)
        }
    }

    /// A doubtful file whose copy in the sync folder is damaged stays as it is, and nothing goes up. It isn't for a later
    /// sync to try again, since each would download the damaged copy anew: this launch passes the book by.
    func testADoubtfulFileWhoseCopyIsDamagedIsPassedBy() async throws {
        let world = try makeWorld(content: PowerCut.whole)
        try await world.fetch.fetch(package: world.placeholder)
        try PowerCut.cutShort.strike(file(of: world))
        let blob = try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" }).blob
        try Data("damaged".utf8).write(to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(blob))
        let pointer = StoreFetch.pointer(in: world.placeholder)
        do {
            try await world.fetch.restoreRemnants(in: world.placeholder, mayFetch: { _ in true }, mayReplace: { true })
            XCTFail("a doubtful file was settled")
        } catch { XCTAssertEqual(error as? SyncProblem, .damaged(file: blob)) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [], "nothing is left in staging")
        XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.cutShort.left)
        XCTAssertEqual(StoreFetch.pointer(in: world.placeholder), pointer)
    }

    /// A book that another sync folder knew isn't held back: this one has no good copy to compare with.
    func testABookOfAnotherStoreIsNotCompared() async throws {
        let world = try makeWorld(content: PowerCut.whole)
        try await world.fetch.fetch(package: world.placeholder)
        try PowerCut.cutShort.strike(file(of: world))
        let elsewhere = StoreFetch(folder: world.fetch.folder, storeID: UUID(), staging: world.fetch.staging)
        try await elsewhere.restoreRemnants(in: world.placeholder, mayFetch: { _ in false }, mayReplace: { false })
        XCTAssertEqual(try Data(contentsOf: file(of: world)), PowerCut.cutShort.left)
    }

    /// A blob not downloaded stops the fetch at once offline, or at the limit; the next fetch goes on from there.
    func testAStopResumesWhereItLeftOff() async throws {
        let world = try makeWorld()
        let text = try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" })
        world.drive.setNotDownloaded(text.blob)
        world.drive.setOffline(true)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("offline")
        } catch { XCTAssertEqual(error as? SyncProblem, .offline) }
        // Files before the stop stay; the pointer says which.
        let partial = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertEqual(partial.files.first { $0.path == "book.txt" }?.onThisDevice, false)

        world.drive.setNotDownloaded(text.blob, false)
        world.drive.setOffline(false)
        try await world.fetch.fetch(package: world.placeholder)
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
    }

    /// A manifest path that would leave the package is refused, and nothing is written outside it.
    func testAManifestPathLeavingThePackageIsRefused() async throws {
        let world = try makeWorld()
        var hostile = world.backup.manifest
        hostile.files[0].path = "../escape.txt"
        let data = try SyncFormats.encode(hostile)
        let name = StoreBackup.manifestName(for: data)
        try world.drive.write(data, to: world.fetch.folder.bookFolder(bookID).appendingPathComponent(name), replacing: false)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        pointer.manifest = name
        try StoreFetch.write(pointer, in: world.placeholder)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("a path leaving the package")
        } catch { XCTAssertEqual(error as? SyncProblem, .damaged(file: "../escape.txt")) }
        let outside = world.placeholder.deletingLastPathComponent().appendingPathComponent("escape.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.path))
    }

    /// A manifest whose bytes are not what its name says is refused.
    func testAManifestThatIsNotItsNameIsRefused() async throws {
        let world = try makeWorld()
        let url = world.fetch.folder.bookFolder(bookID).appendingPathComponent(world.backup.manifestName)
        try world.drive.write(Data("{\"formatVersion\":1}".utf8), to: url, replacing: true)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("a swapped manifest")
        } catch { XCTAssertEqual(error as? SyncProblem, .damaged(file: world.backup.manifestName)) }
    }

    /// What is wrong with a book's copy in the sync folder, in the test of the words for it.
    private enum CopyFault: CaseIterable { case damagedFile, damagedList, fileMissing, laterVersion }

    /// A download that a fault of the copy in the folder stops says which it is (FU94). A damaged copy used to be called a
    /// wrong folder, or one whose files hadn't arrived, and a missing file was read out by its name, a digest. The book's
    /// package stays as it was, so a good copy can still come.
    func testADownloadSaysWhatIsWrongWithTheCopyInTheFolder() async throws {
        for fault in CopyFault.allCases {
            let world = try makeWorld()
            let bookFolder = world.fetch.folder.bookFolder(bookID)
            let blob = bookFolder.appendingPathComponent(try XCTUnwrap(world.backup.manifest.files.first { $0.path == "book.txt" }).blob)
            let words: String
            switch fault {
            case .damagedFile:
                try world.drive.write(Data("tampered".utf8), to: blob, replacing: true)
                words = SyncWording.fetchDamaged
            case .damagedList:
                try world.drive.write(Data("tampered".utf8), to: bookFolder.appendingPathComponent(world.backup.manifestName), replacing: true)
                words = SyncWording.fetchDamaged
            case .fileMissing:
                try FileManager.default.removeItem(at: blob)
                words = SyncWording.fetchIncomplete
            case .laterVersion:
                var later = world.backup.manifest
                later.formatVersion = SyncFormats.currentVersion + 1
                let data = try SyncFormats.encode(later)
                var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
                pointer.manifest = StoreBackup.manifestName(for: data)
                try world.drive.write(data, to: bookFolder.appendingPathComponent(pointer.manifest), replacing: false)
                try StoreFetch.write(pointer, in: world.placeholder)
                words = SyncWording.statusLaterVersion
            }
            let fetch = world.fetch
            let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true }, fetcher: { book, _ in
                _ = try await fetch.fetch(package: book.url)
            })
            do {
                for try await _ in storage.download(BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)) {}
                XCTFail("\(fault): the download went on")
            } catch { XCTAssertEqual(error as? BookCloudError, .provider(words), "\(fault)") }
            XCTAssertFalse(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent("book.txt").path), "\(fault)")
            XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder), "\(fault)")
        }
    }

    /// What may be fetched: relative plain paths, a digest, a blob named by it.
    func testWhatIsSafeToFetch() {
        let digest = String(repeating: "a", count: 64)
        func file(_ path: String, blob: String? = nil, sha: String? = nil) -> StoreManifest.File {
            StoreManifest.File(path: path, sha256: sha ?? digest, blob: blob ?? digest + ".epub", role: "content", size: 1)
        }
        XCTAssertTrue(StoreFetch.isSafe(file("book.epub")))
        XCTAssertTrue(StoreFetch.isSafe(file("tracks/01.mp3")))
        XCTAssertFalse(StoreFetch.isSafe(file("../x")))
        XCTAssertFalse(StoreFetch.isSafe(file("a/../../x")))
        XCTAssertFalse(StoreFetch.isSafe(file("/etc/passwd")))
        XCTAssertFalse(StoreFetch.isSafe(file("a//b")))
        XCTAssertFalse(StoreFetch.isSafe(file("")))
        XCTAssertFalse(StoreFetch.isSafe(file("book.epub", blob: "../" + digest + ".epub")))
        XCTAssertFalse(StoreFetch.isSafe(file("book.epub", blob: "other.epub")))
        XCTAssertFalse(StoreFetch.isSafe(file("book.epub", sha: "short")))
    }

    /// A placeholder made from a row alone, with an empty file list, is missing files: Download Now through
    /// the book storage fetches them, with the manifest's totals, and the book is whole afterwards.
    func testAnEmptyPointerIsMissingAndDownloadNowFetchesIt() async throws {
        let world = try makeWorld()
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        pointer.files = []
        try StoreFetch.write(pointer, in: world.placeholder)
        XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder), "an empty list is not complete")
        XCTAssertNil(StoreFetch.bytesToFetch(world.placeholder), "the manifest knows the size, the pointer does not")

        let fetch = world.fetch
        let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true }, fetcher: { package, progress in
            try await fetch.fetch(package: package.url) { files, bytes, totalFiles, totalBytes in
                progress(BookDownloadProgress(completedFiles: files, totalFiles: totalFiles, completedBytes: bytes, totalBytes: totalBytes))
            }
        })
        let package = BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)
        XCTAssertEqual(storage.state(of: package), .inCloud)
        var last: BookDownloadProgress?
        for try await progress in storage.download(package) { last = progress }
        XCTAssertEqual(last?.totalFiles, world.backup.manifest.files.count, "totals come from the manifest")
        XCTAssertEqual(last?.percent, 100)
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertEqual(storage.state(of: package), .local)
    }

    /// A download fetches nothing once the book's files are here, though they were away as it was asked for and no
    /// download before it is left to wait for: the one before can end between the two (B52). The book is whole then,
    /// also after a download that failed. A fetch would read the store's manifest again, which can fail offline.
    func testADownloadWhoseFilesCameAsItWasAskedForFetchesNothing() async throws {
        for failsFirst in [false, true] {
            let world = try makeWorld()
            let package = BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)
            let file = world.original.appendingPathComponent("book.txt"), destination = world.placeholder.appendingPathComponent("book.txt")
            let whole = try XCTUnwrap(StoreFetch.pointer(in: world.original))
            let arrive = OSAllocatedUnfairLock(initialState: false), fetches = OSAllocatedUnfairLock(initialState: 0)
            let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true }, filesAreAway: { url in
                let away = SyncPlaceholder.filesAreAway(url)
                // Another download brings the files right after this look.
                if away, arrive.withLock({ $0 }) {
                    do {
                        try FileManager.default.copyItem(at: file, to: destination)
                        try StoreFetch.write(whole, in: url)
                    } catch { XCTFail("the files could not be put in place: \(error)") }
                }
                return away
            }, fetcher: { _, _ in
                fetches.withLock { $0 += 1 }
                throw SyncProblem.offline
            })
            if failsFirst {
                do {
                    for try await _ in storage.download(package) {}
                    XCTFail("the first download has no files to bring")
                } catch { XCTAssertEqual(error as? BookCloudError, .offline) }
            }
            let before = fetches.withLock { $0 }
            arrive.withLock { $0 = true }
            do {
                for try await _ in storage.download(package) {}
            } catch { XCTFail("the download of a whole book failed: \(error)") }
            XCTAssertEqual(fetches.withLock { $0 }, before, "a book whose files were here was fetched")
            XCTAssertEqual(storage.state(of: package), .local)
        }
    }

    // MARK: - Files deleted outside TextMouth

    /// A book with files at `paths`, the first its own, whole on this device and backed up. With `isOlder`, by TextMouth
    /// 0.6.10, whose pointer doesn't say that deletions are noted (`StorePointer.notesDeletions`).
    private func makeBook(
        of paths: [String], isOlder: Bool = false
    ) throws -> (package: URL, backup: StoreBackup, sent: StoreBackupResult, drive: SyncTestDrive) {
        let sandbox = try makeSandboxDirectory("store-fetch-tracks")
        let package = sandbox.appendingPathComponent("A.tmb", isDirectory: true)
        for path in paths {
            let file = package.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("The words of \(path)".utf8).write(to: file)
        }
        let source = PackageFileNames.topLevelName(try XCTUnwrap(paths.first))
        let book = Book(id: bookID, title: "Tides", format: .audio, filePath: package.appendingPathComponent(source).path,
                        md5Hash: "tides", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let backup = StoreBackup(folder: SyncFolder(root: drive.root, access: drive), storeID: UUID(), staging: sandbox.appendingPathComponent("Staging"))
        let sent = try backup.back(up: package, bookID: bookID)
        try backup.markUploaded(package: package, bookID: bookID, result: sent)
        if isOlder {
            var pointer = try XCTUnwrap(StoreFetch.storedPointer(in: package))
            pointer.notesDeletions = nil
            try SyncFormats.encode(pointer).write(to: package.appendingPathComponent(StorePointer.fileName))
        }
        return (package, backup, sent, drive)
    }

    /// Someone deletes a synced book's only file from its package, in Finder or in Files. The pointer still says that
    /// the file is here, but the book is one not downloaded: its row says In Cloud, and a download brings the file.
    func testABookWhoseOnlyFileWasDeletedIsDownloadedAgain() async throws {
        let world = try makeWorld()
        let fetch = world.fetch, file = world.placeholder.appendingPathComponent("book.txt")
        let book = BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)
        let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true }, fetcher: { book, _ in
            _ = try await fetch.fetch(package: book.url)
        })
        for try await _ in storage.download(book) {}
        XCTAssertEqual(storage.state(of: book), .local)
        let bytes = try Data(contentsOf: file)

        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(storage.state(of: book), .inCloud)
        XCTAssertEqual(storage.bytesToDownload(of: book), Int64(bytes.count))
        for try await _ in storage.download(book) {}
        XCTAssertEqual(try? Data(contentsOf: file), bytes)
        XCTAssertEqual(storage.state(of: book), .local)
    }

    /// A track that is gone from a book's package, when TextMouth didn't delete it, is away: the row says In Cloud, no
    /// version goes up without it, and a download brings it back, and nothing else (B203). With no track left, though the
    /// folder that held them stays, a download brings all. One that stops after the first track leaves the other away: it
    /// must never go up as deleted.
    func testATrackThatWentMissingIsAwayAndNeverDeleted() async throws {
        let first = "audio/01.mp3", second = "audio/02.mp3"
        let (package, backup, sent, drive) = try makeBook(of: [first, second])
        /// What the next backup's scan finds.
        func look() -> StoreBackupLook {
            StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName, held: sent.manifestName)
        }
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        try FileManager.default.removeItem(at: package.appendingPathComponent(first))
        XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), [first])
        XCTAssertEqual(StoreFetch.bytesToFetch(package), Int64("The words of \(first)".utf8.count))
        XCTAssertEqual(look(), .unchanged)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        try await fetch.fetch(package: package)
        XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(first)), Data("The words of \(first)".utf8))
        XCTAssertFalse(StoreFetch.isMissingFiles(package))

        for track in [first, second] { try FileManager.default.removeItem(at: package.appendingPathComponent(track)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent("audio").path))
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(look(), .unchanged)
        let blob = try XCTUnwrap(sent.manifest.files.first { $0.path == second }?.blob)
        drive.setNotDownloaded(blob)
        do {
            try await fetch.fetch(package: package)
            XCTFail("the second track has not arrived")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased())) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(first).path))
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(look(), .unchanged)

        drive.setNotDownloaded(blob, false)
        try await fetch.fetch(package: package)
        for track in [first, second] {
            XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(track)), Data("The words of \(track)".utf8), track)
        }
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(look(), .unchanged)
    }

    /// A track that an edit replaced, and the next edit again, stays deleted only while the file that took its place is
    /// there. With that gone as well, no device would have the track in any form: the old one is away, and a download
    /// brings it back (B203).
    func testAReplacedTrackComesBackWhenItsReplacementIsGone() async throws {
        let old = "audio/02.flac", next = "audio/02.caf", new = "audio/02.m4a"
        let (package, backup, _, _) = try makeBook(of: ["audio/01.mp3", old])
        for (replaced, name) in [(old, next), (next, new)] {
            try Data("The words of \(replaced), edited".utf8).write(to: package.appendingPathComponent(name))
            try deleteInTextMouth([replaced], replacedBy: name, in: package)
            XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted, [old: name])
            XCTAssertFalse(StoreFetch.isMissingFiles(package), "\(name) is there")
        }

        try FileManager.default.removeItem(at: package.appendingPathComponent(new))
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        try await StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging).fetch(package: package)
        XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(old)), Data("The words of \(old)".utf8))
        XCTAssertNil(StoreFetch.pointer(in: package)?.deleted)
    }

    /// Writes the record of the book in `package`, which names `source`, with an index whose chapters play `tracks` of it,
    /// as an import and a save in the audio editor do before the old file goes.
    private func writeRecord(naming source: String, playing tracks: [String] = [], in package: URL) throws {
        let book = Book(id: bookID, title: "Tides", format: .audio, filePath: package.appendingPathComponent(source).path,
                        md5Hash: "tides", tmbDirectoryName: package.lastPathComponent)
        var info = book.makeBookInfo()
        info.contentIndex = BookContentIndex(
            version: BookContentIndex.currentVersion, kind: .audio, format: .audio, generatedAt: Date(timeIntervalSince1970: 0),
            totalWordCount: 0, totalCharacterCount: 0,
            chapters: tracks.enumerated().map { number, track in
                BookContentChapterIndex(
                    chapterIndex: number, title: track, startCharacterOffset: 0, characterCount: 0, wordCount: 0, headings: [],
                    audio: BookContentAudioChapterIndex(relativeFilePath: track, startTime: 0, duration: 1)
                )
            }
        )
        try info.saveRecord(to: package)
    }

    /// TextMouth 0.6.10 replaced a file of the book, noted nothing, and was updated before it had sent that (B235). The
    /// book's record and index name the new file, so the old one is no file to wait for or to download, and the next
    /// version goes up without it. A loose file in the package changes nothing of this.
    func testWhatAnOlderTextMouthReplacedStaysReplaced() async throws {
        let cases: [(before: [String], gone: [String], new: [String], source: String, tracks: [String])] = [
            (["minutes.txt"], ["minutes.txt"], ["alpha.txt"], "alpha.txt", []),
            (["minutes.mp3"], ["minutes.mp3"], ["zebra.m4a"], "zebra.m4a", []),
            (["Minutes.rtfd/TXT.rtf", "Minutes.rtfd/1.png"], ["Minutes.rtfd"], ["notes.txt"], "notes.txt", []),
            // One track edited, and a whole audiobook replaced by another with some of the same names.
            (["audio/1.mp3", "audio/2.mp3"], ["audio/2.mp3"], ["audio/2.m4a"], "audio", ["1.mp3", "2.m4a"]),
            (["audio/1.mp3", "audio/2.mp3"], ["audio/2.mp3"], ["audio/1.mp3", "audio/Disc 2/1.mp3"], "audio", ["1.mp3", "Disc 2/1.mp3"]),
            // The audio editor reads the index before the old track goes, so it can name both.
            (["audio/1.flac", "audio/2.flac"], ["audio/2.flac"], ["audio/2.m4a"], "audio", ["1.flac", "2.flac", "2.m4a"]),
            // Replaced, and the new track then edited.
            (["minutes.flac"], ["minutes.flac"], ["audio/1.m4a"], "audio", ["1.flac", "1.m4a"]),
        ]
        for (before, gone, new, source, tracks) in cases {
            for isLooseFileThere in [false, true] {
                let (package, backup, sent, _) = try makeBook(of: before, isOlder: true)
                if isLooseFileThere { try Data("Loose.".utf8).write(to: package.appendingPathComponent("loose.txt")) }
                for path in new {
                    let file = package.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data("The new words of \(path)".utf8).write(to: file)
                }
                try writeRecord(naming: source, playing: tracks, in: package)
                for path in gone { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }

                XCTAssertFalse(StoreFetch.isMissingFiles(package), "\(new)")
                XCTAssertFalse(StoreFetch.wereFilesDeleted(in: package), "\(new)")
                XCTAssertEqual(StoreBackup.look(
                    at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName, held: sent.manifestName, source: source
                ), .changed, "\(new)")
                let next = try backup.back(up: package, bookID: bookID, source: source)
                let expected = before.filter { path in !gone.contains { path == $0 || path.hasPrefix($0 + "/") } }
                XCTAssertEqual(
                    Set(next.manifest.files.filter(\.isBookFile).map(\.path)), Set(expected + new + (isLooseFileThere ? ["loose.txt"] : []))
                )

                // Another device takes it, and its row names the new file.
                guard !isLooseFileThere else { continue }
                let peer = package.deletingLastPathComponent().appendingPathComponent("B.tmb", isDirectory: true)
                try FileManager.default.createDirectory(at: peer, withIntermediateDirectories: true)
                try StoreFetch.write(StoreFetch.placeholderPointer(storeID: backup.storeID, manifestName: sent.manifestName, manifest: sent.manifest), in: peer)
                let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                try await fetch.fetch(package: peer)
                let outcome = try await fetch.update(package: peer, to: next.manifestName, takesDerivedText: false, source: before[0])
                XCTAssertEqual(outcome.contentPath, source)
            }
        }
    }

    /// A narrated EPUB that an older TextMouth read as a text was replaced by itself, and is a recording now. Its files are the
    /// very same, and it is a new version all the same, or the other devices would go on reading the text (B250).
    func testABookThatTurnsIntoARecordingIsANewVersionWithTheSameFiles() async throws {
        let file = "minutes.epub"
        let (package, backup, asText, _) = try makeBook(of: [file])
        let peer = package.deletingLastPathComponent().appendingPathComponent("B.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: package, to: peer)
        /// What the backup's scan finds of the book, whose row says that it is a recording.
        func look() -> StoreBackupLook {
            StoreBackup.look(
                at: package, bookID: bookID, storeID: backup.storeID, recorded: asText.manifestName, held: asText.manifestName,
                source: file, rowIsAudio: true
            )
        }
        XCTAssertEqual(look(), .holdsAnotherVersion, "the package was read as a text, so the row is behind")
        try writeRecord(naming: file, playing: [file], in: package)
        XCTAssertEqual(look(), .changed)

        let asRecording = try backup.back(up: package, bookID: bookID, source: file, changesKind: true)
        XCTAssertNotEqual(asRecording.manifestName, asText.manifestName)
        XCTAssertEqual(asRecording.manifest.files.filter(\.travels), asText.manifest.files.filter(\.travels))
        let outcome = try await StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging).update(
            package: peer, to: asRecording.manifestName, takesDerivedText: true, changesKind: true, source: file
        )
        XCTAssertTrue(outcome.changedContent, "the other device reads the file again")
        XCTAssertEqual(outcome.contentPath, file)
    }

    /// Replace Existing on TextMouth 0.6.10 left out a transcript that didn't fit the new audio, so it doesn't come back
    /// beside it (B235). Beside one edited track of several it would fit, and one that is gone is away. A download then
    /// brings only the transcript, even though the row takes the name that the version still gives the book.
    func testWhatWentWithTheReplacedFileStaysDeleted() async throws {
        let transcript = TextMouthPaths.transcriptFileName
        for (before, old, new, source, tracks) in [
            (["minutes.mp3", transcript], "minutes.mp3", "zebra.m4a", "zebra.m4a", []),
            (["audio/1.mp3", "audio/2.mp3", transcript], "audio/2.mp3", "audio/2.m4a", "audio", ["1.mp3", "2.m4a"]),
        ] {
            let (package, backup, _, _) = try makeBook(of: before, isOlder: true)
            try Data("The new words.".utf8).write(to: package.appendingPathComponent(new))
            try writeRecord(naming: source, playing: tracks, in: package)
            for path in [old, transcript] { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }

            let isWhole = tracks.isEmpty
            XCTAssertEqual(StoreFetch.isMissingFiles(package), !isWhole)
            XCTAssertEqual(StoreFetch.wereFilesDeleted(in: package), !isWhole)
            if !isWhole {
                let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                let name = try await fetch.fetch(package: package)
                try writeRecord(naming: try XCTUnwrap(name), playing: ["1.mp3"], in: package)
                XCTAssertFalse(StoreFetch.isMissingFiles(package), "the replacement is noted")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent(old).path))
            let next = try backup.back(up: package, bookID: bookID, source: source)
            let left = next.manifest.files.map(\.path)
            XCTAssertFalse(left.contains(old))
            XCTAssertTrue(left.contains(new))
            XCTAssertEqual(left.contains(transcript), !isWhole)
        }
    }

    /// The audio editor replaced a book's only audio, and its transcript was then deleted in Finder. A download brings the
    /// transcript, and leaves the row at the new audio: the name that the version gives the book is gone (B235).
    func testADownloadNamesNoFileThatWasReplaced() async throws {
        let transcript = TextMouthPaths.transcriptFileName
        let (package, backup, _, _) = try makeBook(of: ["minutes.mp3", transcript])
        try Data("The new words.".utf8).write(to: package.appendingPathComponent("minutes.m4a"))
        for path in ["minutes.mp3", transcript] { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }
        StoreFetch.noteDeleted(["minutes.mp3"], replacedBy: "minutes.m4a", in: package)

        let name = try await StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging).fetch(package: package)
        XCTAssertNil(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(transcript).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent("minutes.mp3").path))
    }

    /// A file that is gone, and that nothing in the book itself says TextMouth replaced, is away: a loose file of the right
    /// kind in its package proves nothing. Nor does a new file that is gone as well, one that the index names where it
    /// names the lost one too, an index that only no longer names the lost one, also where it names one added in Finder, a
    /// folder whose index can't be read, or a name written with other capitals (B203, B235). The pointer written anew in the
    /// place of a damaged one can't tell either, and goes by the same signs (FU80).
    func testALostFileIsNeverTakenForAReplacedOne() async throws {
        let cases: [(before: [String], lost: String, loose: String, source: String, tracks: [String])] = [
            (["minutes.txt"], "minutes.txt", "alpha.txt", "minutes.txt", []),
            (["minutes.txt"], "minutes.txt", "alpha.txt", "notes.txt", []),
            (["audio/1.mp3", "audio/2.mp3"], "audio/2.mp3", "audio/2.m4a", "audio", ["1.mp3"]),
            (["audio/1.mp3", "audio/2.mp3"], "audio/2.mp3", "audio/bonus.mp3", "audio", ["1.mp3", "bonus.mp3"]),
            (["audio/1.mp3", "audio/2.mp3"], "audio/2.mp3", "audio/2.m4a", "audio", []),
            (["audio/1.mp3", "audio/2.mp3"], "audio/2.mp3", "audio/2.m4a", "audio", ["1.mp3", "2.mp3"]),
            (["audio/1.mp3", "audio/2.mp3"], "audio/2.mp3", "audio/3.mp3", "audio", ["1.mp3", "2.mp3", "3.mp3"]),
            (["audio/Disc/1.mp3", "audio/Disc/2.mp3"], "audio/Disc/2.mp3", "audio/3.mp3", "audio", ["disc/1.mp3", "disc/2.mp3", "3.mp3"]),
            (["Minutes.rtfd/TXT.rtf", "Minutes.rtfd/1.png"], "Minutes.rtfd/1.png", "notes.txt", "Minutes.rtfd", []),
            (["Minutes.rtfd/TXT.rtf", "appendix.txt"], "appendix.txt", "notes.txt", "Minutes.rtfd", []),
        ]
        for (before, lost, loose, source, tracks) in cases {
            for isPointerDamaged in [false, true] {
                let (package, backup, sent, _) = try makeBook(of: before, isOlder: true), told = "\(tracks), damaged: \(isPointerDamaged)"
                let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                try writeRecord(naming: source, playing: tracks, in: package)
                try Data("Loose.".utf8).write(to: package.appendingPathComponent(loose))
                try FileManager.default.removeItem(at: package.appendingPathComponent(lost))
                if isPointerDamaged {
                    try Data().write(to: package.appendingPathComponent(StorePointer.fileName))
                    try await fetch.mendPointer(in: package, of: bookID, newest: sent.manifestName)
                }
                XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), [lost], told)
                XCTAssertThrowsError(try backup.back(up: package, bookID: bookID, source: source), told) {
                    XCTAssertTrue($0 is StoreBackup.FilesAreAway, told)
                }
                try await fetch.fetch(package: package)
                XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(lost)), Data("The words of \(lost)".utf8), told)
                XCTAssertEqual(StoreFetch.pointer(in: package)?.manifest, sent.manifestName)
            }
        }

        // Of two edited tracks, the new file of one is gone too: both old ones are away, since no device may have the other.
        let tracks = ["audio/1.mp3", "audio/2.mp3"], (package, _, _, _) = try makeBook(of: tracks, isOlder: true)
        try writeRecord(naming: "audio", playing: ["1.m4a", "2.m4a"], in: package)
        try Data("The new words.".utf8).write(to: package.appendingPathComponent("audio/1.m4a"))
        for path in tracks { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }
        XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), tracks)
    }

    /// A file of a book is lost, and then the audio editor gives another one a new file. The index, made afresh from what
    /// is in the package, names the new file and not the lost one, which was not replaced for that: it is away, a download
    /// brings it, and the next version lists it (B203, B235). So it is whether or not the editor noted what it replaced,
    /// as TextMouth 0.6.10 did not.
    func testAFileLostBeforeAnotherWasEditedComesBack() async throws {
        let transcript = TextMouthPaths.transcriptFileName
        let cases: [(before: [String], lost: String, edited: String, new: String, added: [String])] = [
            (["audio/1.flac", "audio/2.flac", "audio/3.flac"], "audio/3.flac", "audio/2.flac", "audio/2.m4a", []),
            // No track is left as it was sent, nor when a person has put another one there.
            (["audio/1.flac", "audio/2.flac"], "audio/2.flac", "audio/1.flac", "audio/1.m4a", []),
            (["audio/1.flac", "audio/2.flac"], "audio/2.flac", "audio/1.flac", "audio/1.m4a", ["audio/bonus.mp3"]),
            // Only its name is the edited track's.
            (["audio/1.flac", "audio/2.flac", "audio/2.pdf"], "audio/2.pdf", "audio/2.flac", "audio/2.m4a", []),
            (["minutes.flac", transcript], transcript, "minutes.flac", "minutes.m4a", []),
        ]
        for (before, lost, edited, new, added) in cases {
            for isNoted in [false, true] {
                let (package, backup, _, _) = try makeBook(of: before, isOlder: true)
                try FileManager.default.removeItem(at: package.appendingPathComponent(lost))
                for path in [new] + added { try Data("The new words of \(path)".utf8).write(to: package.appendingPathComponent(path)) }
                let source = PackageFileNames.topLevelName(new)
                let tracks = (before + [new] + added).filter { $0 != lost && $0.hasPrefix("audio/") && !$0.hasSuffix(".pdf") }
                    .map { String($0.dropFirst("audio/".count)) }
                try writeRecord(naming: source, playing: tracks, in: package)
                try FileManager.default.removeItem(at: package.appendingPathComponent(edited))
                if isNoted { StoreFetch.noteDeleted([edited], replacedBy: new, in: package) }

                XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), [lost], "noted: \(isNoted)")
                XCTAssertThrowsError(try backup.back(up: package, bookID: bookID, source: source)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
                try await StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging).fetch(package: package)
                XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(lost)), Data("The words of \(lost)".utf8))
                let next = try backup.back(up: package, bookID: bookID, source: source).manifest.files.filter { $0.isBookFile || $0.path == transcript }
                XCTAssertEqual(Set(next.map(\.path)), Set(before + [new] + added).subtracting([edited]), "noted: \(isNoted)")
            }
        }
    }

    /// A book has a track in two formats, and one of the two is lost. The other one's new file has the name that the lost
    /// one's would have, and took the place of only one: the lost one is away. With no note to tell which, both are (B235).
    func testANewFileTookThePlaceOfOneFileOnly() async throws {
        let lost = "audio/2.flac", edited = "audio/2.mp3", new = "audio/2.m4a"
        // With another track that is as it was sent, and with none, as Replace Existing would leave the book.
        for (isOlder, isNoted, others) in [(true, false, ["1.flac"]), (true, false, []), (true, true, ["1.flac"]), (true, true, []), (false, true, [])] {
            let (package, backup, _, _) = try makeBook(of: others.map { "audio/\($0)" } + [lost, edited], isOlder: isOlder)
            try FileManager.default.removeItem(at: package.appendingPathComponent(lost))
            try Data("The new words.".utf8).write(to: package.appendingPathComponent(new))
            try writeRecord(naming: "audio", playing: others + ["2.m4a"], in: package)
            try FileManager.default.removeItem(at: package.appendingPathComponent(edited))
            if isNoted { StoreFetch.noteDeleted([edited], replacedBy: new, in: package) }

            XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), isNoted ? [lost] : [lost, edited])
            XCTAssertThrowsError(try backup.back(up: package, bookID: bookID, source: "audio")) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        }
    }

    /// Only a file that is gone under a pointer from TextMouth 0.6.10 or earlier can have been replaced without a note.
    /// Since then each deletion is noted, so whatever else is gone was lost, even where the book opens another file in its
    /// place: a loose one, once the library's index was made anew from the packages (B235).
    func testAFileGoneWithoutANoteIsLostOnceDeletionsAreNoted() throws {
        for (before, new, source, tracks) in [
            (["minutes.epub"], "minutes 2.epub", "minutes 2.epub", []),
            (["audio/1.mp3", "audio/2.mp3"], "audio/bonus.mp3", "audio", ["bonus.mp3"]),
        ] {
            for isOlder in [false, true] {
                let (package, _, _, _) = try makeBook(of: before, isOlder: isOlder)
                try Data("Loose.".utf8).write(to: package.appendingPathComponent(new))
                try writeRecord(naming: source, playing: tracks, in: package)
                for path in before { try FileManager.default.removeItem(at: package.appendingPathComponent(path)) }
                XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), isOlder ? [] : before)
            }
        }
    }

    /// TextMouth 0.6.10 replaced a track and was updated before it had sent that. Then another track is edited. The note
    /// of that one, written into the pointer that 0.6.10 left, doesn't make the first one pass for lost, and the next
    /// pointer that is written notes both (B235).
    func testANoteLeavesWhatAnOlderVersionReplacedToBeFound() throws {
        let (package, backup, _, _) = try makeBook(of: ["audio/1.flac", "audio/2.flac", "audio/3.flac"], isOlder: true)
        for track in ["1", "2"] {
            try Data("The new words.".utf8).write(to: package.appendingPathComponent("audio/\(track).m4a"))
            try FileManager.default.removeItem(at: package.appendingPathComponent("audio/\(track).flac"))
        }
        try writeRecord(naming: "audio", playing: ["1.m4a", "2.m4a", "3.flac"], in: package)
        StoreFetch.noteDeleted(["audio/2.flac"], replacedBy: "audio/2.m4a", in: package)
        XCTAssertEqual(StoreFetch.storedPointer(in: package)?.deleted, ["audio/2.flac": "audio/2.m4a"])
        XCTAssertNil(StoreFetch.storedPointer(in: package)?.notesDeletions)
        XCTAssertFalse(StoreFetch.isMissingFiles(package))

        try StoreFetch.write(try XCTUnwrap(StoreFetch.pointer(in: package)), in: package)
        XCTAssertEqual(StoreFetch.storedPointer(in: package)?.deleted, ["audio/1.flac": "audio/1.m4a", "audio/2.flac": "audio/2.m4a"])
        XCTAssertEqual(StoreFetch.storedPointer(in: package)?.notesDeletions, true)
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        let next = try backup.back(up: package, bookID: bookID, source: "audio").manifest.files.filter(\.isBookFile)
        XCTAssertEqual(next.map(\.path), ["audio/1.m4a", "audio/2.m4a", "audio/3.flac"])
    }

    /// TextMouth deletes a transcript while the book's tracks arrive. The download goes on to its end, and the
    /// transcript stays deleted and goes up so.
    func testADeletionDuringADownloadStays() async throws {
        let tracks = ["audio/01.mp3", "audio/02.mp3"], transcript = TextMouthPaths.transcriptFileName
        let (package, backup, sent, _) = try makeBook(of: tracks + [transcript])
        try FileManager.default.removeItem(at: package.appendingPathComponent("audio"))
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        try await fetch.fetch(package: package) { _, _, _, _ in
            // After the first track. After the second there is none left to delete.
            try? deleteInTextMouth([transcript], in: package)
        }
        XCTAssertTrue(tracks.allSatisfy { FileManager.default.fileExists(atPath: package.appendingPathComponent($0).path) })
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(
            StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName, held: sent.manifestName), .changed
        )
        XCTAssertEqual(try backup.back(up: package, bookID: bookID).manifest.files.filter(\.travels).map(\.path), tracks)
    }

    /// An older TextMouth sent what a stopped edit or save had left in the package. This one never does, and tidies such
    /// files away without a word: one that is gone is no file to wait for or to download.
    func testAGoneFileThatNoLongerTravelsIsNotAway() throws {
        let leftover = ".\(UUID().uuidString)-chapter.m4a"
        let (package, _, _, _) = try makeBook(of: ["audio/01.mp3"])
        XCTAssertTrue(StoreBackup.isLeftOut(leftover))
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        pointer.files.append(StorePointer.File(path: leftover, sha256: "0", size: 1, modified: 1, onThisDevice: true))
        try StoreFetch.write(pointer, in: package)
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        XCTAssertFalse(StoreFetch.wereFilesDeleted(in: package))
    }

    /// Deleting all that is here of a book in Finder or the Files app does what Remove Download does: the book is one
    /// not downloaded, a download brings every file back, and no device gets a deletion. So also when only a part of it
    /// was here, as after a cancelled download or another device's new track, whichever part that was, and when its
    /// transcript went with it.
    func testDeletingAllThatIsHereOfABookDeletesNoneOfIt() async throws {
        let tracks = ["audio/01.mp3", "audio/02.mp3", "audio/03.mp3"], transcript = TextMouthPaths.transcriptFileName
        for away in [[], [tracks[2]], [tracks[0]], [tracks[0], tracks[1]]] {
            let (package, backup, sent, _) = try makeBook(of: tracks + [transcript])
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
            for index in pointer.files.indices where away.contains(pointer.files[index].path) {
                pointer.files[index].onThisDevice = false
            }
            try StoreFetch.write(pointer, in: package)
            for name in ["audio", transcript] { try FileManager.default.removeItem(at: package.appendingPathComponent(name)) }

            XCTAssertTrue(StoreFetch.isMissingFiles(package), "\(away)")
            let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            try await fetch.fetch(package: package)
            for path in tracks + [transcript] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(path).path), "\(away): \(path)")
            }
            XCTAssertEqual(
                StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName, held: sent.manifestName),
                .unchanged, "\(away)"
            )
        }
    }

    /// Only files someone deleted outside TextMouth, all of a book's or one track of two, keep it in the cloud as Remove
    /// Download does (B149, B203). A book that is whole, that TextMouth deleted a track from, or that is away for another
    /// reason is none of those: Remove Download freed it, its download stopped part way, it was never fetched, or the
    /// folder that holds it is away or can't be read.
    func testOnlyFilesDeletedOutsideTextMouthCountAsDeleted() async throws {
        let first = "audio/01.mp3", second = "audio/02.mp3"
        let (package, backup, sent, drive) = try makeBook(of: [first, second])
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        let audio = package.appendingPathComponent("audio"), elsewhere = package.deletingLastPathComponent().appendingPathComponent("Elsewhere")
        /// Checks that nothing passes for deleted, in the case `name`.
        func assertNotDeleted(_ name: String, line: UInt = #line) { XCTAssertFalse(StoreFetch.wereFilesDeleted(in: package), name, line: line) }
        assertNotDeleted("whole")
        try FileManager.default.moveItem(at: package, to: elsewhere)
        assertNotDeleted("the package is away")
        try FileManager.default.moveItem(at: elsewhere, to: package)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: audio.path)
        assertNotDeleted("the folder can't be read")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: audio.path)

        let track = package.appendingPathComponent(first), bytes = try Data(contentsOf: track)
        try deleteInTextMouth([first], in: package)
        assertNotDeleted("TextMouth deleted the track")
        try bytes.write(to: track)
        StoreFetch.forgetUndoneDeletions(in: package)
        try FileManager.default.removeItem(at: track)
        XCTAssertTrue(StoreFetch.wereFilesDeleted(in: package), "one track is left")
        try FileManager.default.removeItem(at: audio)
        XCTAssertTrue(StoreFetch.wereFilesDeleted(in: package))

        // From here on the book is away as any other is: the download has begun.
        let blob = try XCTUnwrap(sent.manifest.files.first { $0.path == second }?.blob)
        drive.setNotDownloaded(blob)
        _ = try? await fetch.fetch(package: package)
        XCTAssertTrue(FileManager.default.fileExists(atPath: package.appendingPathComponent(first).path))
        assertNotDeleted("the download stopped after one track")
        drive.setNotDownloaded(blob, false)
        try await fetch.fetch(package: package)
        _ = try await StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            .removeDownload(of: package, bookID: bookID, mayDownload: true)
        assertNotDeleted("Remove Download freed it")
        var bare = try XCTUnwrap(StoreFetch.pointer(in: package))
        bare.files = []
        try StoreFetch.write(bare, in: package)
        assertNotDeleted("never fetched")
    }

    /// 0.6.10 uploads what is left of a book whose own files were deleted from its package, and 0.6.9 calls a Kindle
    /// book's page file the book's own. A version with none of the book's own files is no deletion of them: each stays,
    /// or stays to be downloaded, and the next backup puts them all back.
    func testAVersionWithNoneOfTheBooksFilesDeletesNone() async throws {
        for paths in [["audio/01.mp3", "audio/02.mp3"], ["part one.epub", "part two.epub"], ["Harbour.mobi", "Harbour.apnx"]] {
            for isFreed in [false, true] {
                let (package, backup, sent, drive) = try makeBook(of: paths)
                if isFreed {
                    _ = try await StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                        .removeDownload(of: package, bookID: bookID, mayDownload: true)
                    for file in sent.manifest.files { drive.setNotDownloaded(file.blob, false) }
                }
                let own = sent.manifest.files.filter(\.isBookFile).map(\.path)
                var lost = sent.manifest
                lost.files = lost.files.filter { !own.contains($0.path) }.map { file in
                    var file = file
                    if paths.contains(file.path) { file.role = "content" }
                    return file
                }
                let data = try SyncFormats.encode(lost), name = StoreBackup.manifestName(for: data)
                try drive.write(data, to: backup.folder.bookFolder(bookID).appendingPathComponent(name), replacing: false)

                let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                let outcome = try await fetch.update(package: package, to: name, takesDerivedText: false)
                XCTAssertFalse(outcome.changedContent, "\(paths), freed: \(isFreed)")
                XCTAssertEqual(StoreFetch.isMissingFiles(package), isFreed, "\(paths)")
                if isFreed { try await fetch.fetch(package: package) }
                for path in paths {
                    XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(path)), Data("The words of \(path)".utf8), "\(path), freed: \(isFreed)")
                }
                XCTAssertTrue(StoreBackup.looksChanged(package, since: try XCTUnwrap(StoreFetch.pointer(in: package))), "\(paths)")
                let next = try backup.back(up: package, bookID: bookID)
                XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.path), own)
            }
        }
    }

    /// A device that never downloaded the book knows its files only by the version its placeholder names. One that lists
    /// none of them comes in from an older TextMouth, and the book can still be downloaded, and goes up whole again.
    func testAPlaceholderStillDownloadsTheFilesALaterVersionLeftOut() async throws {
        for (name, pages) in [("book.txt", [:]), ("Harbour.mobi", ["Harbour.apnx": "pages"]), ("content.md.notes.txt", [:])] {
            let world = try makeWorld(named: name), package = world.placeholder
            try makeBarePlaceholder(world, for: world.backup.manifestName)
            let lost = try publishFromOlderVersion(1, named: name, in: world, role: nil, beside: pages)
            _ = try await world.fetch.update(package: package, to: lost, takesDerivedText: false)
            XCTAssertTrue(StoreFetch.isMissingFiles(package), name)
            let fetched = try await world.fetch.fetch(package: package)
            XCTAssertEqual(fetched, name)
            XCTAssertEqual(try? Data(contentsOf: package.appendingPathComponent(name)), try Data(contentsOf: world.original.appendingPathComponent(name)))
            let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging)
            XCTAssertEqual(StoreBackup.look(at: package, bookID: bookID, storeID: world.fetch.storeID, recorded: lost, held: lost, source: name), .changed)
            let next = try backup.back(up: package, bookID: bookID, source: name)
            XCTAssertEqual(next.manifest.contentPath, name)
        }
    }

    /// Every read of a pointer looks whether the book's files are there: once for each file listed as here, and never for
    /// one that is away. Only a book that lacks one of its own has its package listed, once, and where the package holds
    /// any of them, its record read.
    func testAReadOfThePointerLooksOnceForEachFile() throws {
        let tracks = (1...200).map { "audio/\($0).mp3" }
        let whole = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: bookID, manifest: "m", uploaded: "m",
            files: (tracks + [TextMouthPaths.transcriptFileName]).map {
                StorePointer.File(path: $0, sha256: "", size: 1, modified: 1, onThisDevice: true)
            }
        )
        /// Reads `pointer` with only the files `here` in the package, whose record can't be read: the pointer, the looks,
        /// and the listings.
        func read(_ pointer: StorePointer, here: [String]) -> (pointer: StorePointer, looks: Int, listings: Int) {
            var looks = 0, listings = 0, records = 0
            let read = pointer.markingMissingFilesAway(
                isGone: { looks += 1; return !here.contains($0) },
                holdsBookFile: { listings += 1; return !here.isEmpty },
                opened: { records += 1; return [] },
                isAsRecorded: { _ in XCTFail("the book opens no new file"); return true }
            )
            XCTAssertEqual(records, here.isEmpty ? 0 : listings)
            return (read, looks, listings)
        }
        let transcript = TextMouthPaths.transcriptFileName
        // The last case holds a file under a name the pointer doesn't know, and nothing it does know.
        for (here, away, listings) in [
            (tracks + [transcript], [], 0), (tracks, [transcript], 0),
            (Array(tracks.dropFirst()) + [transcript], [tracks[0]], 1), (["audio/new.mp3"], tracks + [transcript], 1)
        ] {
            let look = read(whole, here: here)
            XCTAssertEqual(look.pointer.files.filter { !$0.onThisDevice }.map(\.path), away)
            XCTAssertEqual(look.looks, 201)
            XCTAssertEqual(look.listings, listings)
        }
        // All away, as Remove Download leaves them: nothing is looked for.
        let nothing = read(whole, here: []).pointer, again = read(nothing, here: [])
        XCTAssertEqual(again.pointer, nothing)
        XCTAssertEqual(again.looks, 0)
        XCTAssertEqual(again.listings, 0)
    }

    /// A fetch stopped part way still reads as missing files, goes on from where it stopped, and fetches only the rest;
    /// until then opening the book takes the download path (the storage says In Cloud).
    func testAPartialFetchReadsAsMissingAndResumes() async throws {
        let world = try makeWorld()
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        pointer.files = []
        try StoreFetch.write(pointer, in: world.placeholder)
        let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true })
        let package = BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)

        // The last file's blob has not arrived: the fetch stops after the others.
        let last = try XCTUnwrap(world.backup.manifest.files.last)
        world.drive.setNotDownloaded(last.blob)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("the last blob is not here")
        } catch { XCTAssertEqual(error as? SyncProblem, .notDownloaded(device: bookID.uuidString.lowercased())) }

        XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder), "a stopped fetch is not a whole book")
        XCTAssertEqual(storage.state(of: package), .inCloud, "opening it takes the download path")
        let listed = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder)).files
        XCTAssertEqual(listed.count, world.backup.manifest.files.count, "every file is listed from the start")
        XCTAssertEqual(listed.filter(\.onThisDevice).count, listed.count - 1)

        // It arrives: the next fetch fetches only the rest.
        world.drive.setNotDownloaded(last.blob, false)
        let reported = ProgressLog()
        try await world.fetch.fetch(package: world.placeholder) { files, bytes, _, _ in reported.add(files, bytes) }
        XCTAssertEqual(reported.files, [world.backup.manifest.files.count], "only the last file was fetched")
        XCTAssertFalse(StoreFetch.isMissingFiles(world.placeholder))
        XCTAssertEqual(storage.state(of: package), .local)
    }

    /// A book edited on another device (the same path, new bytes) is fetched again: the old text is never marked present
    /// under the new digest.
    func testAChangedFileIsFetchedAgainAndTheOldBytesAreNotMarkedPresent() async throws {
        let world = try makeWorld()
        try await world.fetch.fetch(package: world.placeholder)
        let old = try Data(contentsOf: world.placeholder.appendingPathComponent("book.txt"))
        XCTAssertEqual(old, Data("the book's text, long enough to matter".utf8))

        // The text is edited where the book came from, and backed up again: a new manifest.
        try Data("the edited text".utf8).write(to: world.original.appendingPathComponent("book.txt"))
        let backup = StoreBackup(folder: world.fetch.folder, storeID: world.fetch.storeID, staging: world.fetch.staging.appendingPathComponent("again"))
        let second = try backup.back(up: world.original, bookID: bookID)
        XCTAssertNotEqual(second.manifestName, world.backup.manifestName)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder))
        pointer.manifest = second.manifestName
        try StoreFetch.write(pointer, in: world.placeholder)

        let reported = ProgressLog()
        try await world.fetch.fetch(package: world.placeholder) { files, bytes, _, _ in reported.add(files, bytes) }
        XCTAssertEqual(try Data(contentsOf: world.placeholder.appendingPathComponent("book.txt")), Data("the edited text".utf8))
        let listed = try XCTUnwrap(StoreFetch.pointer(in: world.placeholder)).files
        let book = try XCTUnwrap(listed.first { $0.path == "book.txt" })
        XCTAssertEqual(book.sha256, second.manifest.files.first { $0.path == "book.txt" }?.sha256, "recorded under the new digest")
        XCTAssertTrue(book.onThisDevice)
        XCTAssertEqual(reported.files, [3], "only the changed file was fetched again: the other two already matched the manifest")
    }

    /// While sync is off the book storage reads no pointer: a placeholder's package is answered as the live storage does.
    func testNoPointerIsReadWhileSyncIsOff() throws {
        let world = try makeWorld()
        let storage = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { false })
        let package = BookPackage(bookID: bookID, url: world.placeholder, isPackage: true, isAudio: false)
        XCTAssertEqual(storage.state(of: package), .local)
        XCTAssertNil(storage.bytesToDownload(of: package))
        let on = StoreBookStorage(wrapping: LocalBookStorage(), isSyncOn: { true })
        XCTAssertEqual(on.state(of: package), .inCloud)
    }

    /// A pointer of another store is not fetched.
    func testAnotherStoreIsRefused() async throws {
        var world = try makeWorld()
        world.fetch = StoreFetch(folder: world.fetch.folder, storeID: UUID(), staging: world.fetch.staging)
        do {
            try await world.fetch.fetch(package: world.placeholder)
            XCTFail("another store")
        } catch { XCTAssertEqual(error as? SyncProblem, .anotherStore) }
    }

    /// A cancelled fetch stops between files and leaves the pointer true.
    func testCancellationStopsBetweenFiles() async throws {
        let world = try makeWorld()
        // The task starts only once it is cancelled, so a fetch that ignored cancellation would bring every file.
        let task = Task { () -> String? in
            while !Task.isCancelled { await Task.yield() }
            return try await world.fetch.fetch(package: world.placeholder)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled fetch went on")
        } catch is CancellationError {
        } catch { XCTFail("\(error)") }
        XCTAssertTrue(StoreFetch.isMissingFiles(world.placeholder), "nothing was fetched")
        // Whatever the pointer claims is here, is here.
        for file in StoreFetch.pointer(in: world.placeholder)?.files ?? [] where file.onThisDevice {
            XCTAssertTrue(FileManager.default.fileExists(atPath: world.placeholder.appendingPathComponent(file.path).path), file.path)
        }
    }
}

extension StoreFetchTests {
    /// A second book can occupy the same path by the time the next
    /// file arrives. Neither its pointer nor its files belong to us.
    func testAFetchLeavesAReplacementAtTheSamePathAlone() async throws {
        let world = try makeWorld()
        let package = world.placeholder
        let other = UUID()
        do {
            try await world.fetch.fetch(package: package) { files, _, _, _ in
                guard files == 1, var pointer = StoreFetch.pointer(in: package) else { return }
                pointer.bookID = other
                do {
                    try StoreFetch.write(pointer, in: package)
                } catch {
                    XCTFail("Could not substitute the second book: \(error)")
                }
            }
            XCTFail("The fetch wrote to a different book")
        } catch {
            XCTAssertTrue(error is StoreFetch.UpdateDeferred, "\(error)")
            XCTAssertEqual(StoreBookStorage.cloudError(for: error) as? BookCloudError, .provider("Try again in a moment."))
        }
        XCTAssertEqual(StoreFetch.pointer(in: package)?.bookID, other)
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent("contentIndex.json").path))
    }

    /// A book deleted while its files arrive stays deleted: the fetch makes no package again, which the next
    /// launch would take for a book and bring back. A book that only moved can be asked for again.
    func testABookDeletedWhileItsFilesArriveStaysDeleted() async throws {
        let world = try makeWorld()
        let package = world.placeholder
        do {
            try await world.fetch.fetch(package: package) { files, _, _, _ in
                if files == 1 { try? FileManager.default.removeItem(at: package) }
            }
            XCTFail("the fetch of a deleted book went on")
        } catch {
            XCTAssertTrue(error is StoreFetch.PackageGone, "\(error)")
            XCTAssertEqual(StoreBookStorage.cloudError(for: error) as? BookCloudError, .provider("Try again in a moment."))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.fetch.staging.path), [], "the file that arrived too late is gone")
    }
}

/// Collects the fetch's progress reports.
///
/// `@unchecked Sendable`: `values` is read and changed only under `lock`.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Int] = []
    func add(_ files: Int, _ bytes: Int64) { lock.lock(); values.append(files); lock.unlock() }
    var files: [Int] { lock.lock(); defer { lock.unlock() }; return values }
}
