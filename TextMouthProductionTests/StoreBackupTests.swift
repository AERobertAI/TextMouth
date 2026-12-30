import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's backup into the store (FR43, section 8): blobs named by their
/// SHA-256 and never copied twice or over a file, a manifest that leaves out
/// the pointer and caches, the order and the budget, and what a crash
/// halfway leaves.
final class StoreBackupTests: XCTestCase {
    /// A made-up book.
    private let bookID = UUID(uuidString: "44444444-4444-4444-4444-444444444444") ?? UUID()

    /// A package with a content file, a record, and things the manifest leaves out.
    private func makePackage(in sandbox: URL, content: String = "Chapter one.") throws -> URL {
        let package = sandbox.appendingPathComponent("Book.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package.appendingPathComponent("cachedAudio"), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: package.appendingPathComponent("book.epub"))
        try Data("{\"title\":\"T\"}".utf8).write(to: package.appendingPathComponent("bookInfo.json"))
        try Data("text".utf8).write(to: package.appendingPathComponent("content.md"))
        try Data("junk".utf8).write(to: package.appendingPathComponent(".DS_Store"))
        try Data("cache".utf8).write(to: package.appendingPathComponent("cachedAudio/a.caf"))
        return package
    }

    /// A package whose book file is a ZIP with an encrypted entry, beside its derived text and
    /// the plain copy a password removal leaves while it writes.
    private func makeProtectedPackage(in sandbox: URL) throws -> URL {
        let package = sandbox.appendingPathComponent("Locked.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let zip = try makeTemporaryZip(prefix: "locked", entries: ["a.txt": Data("words".utf8)])
        try FileManager.default.moveItem(at: zip, to: package.appendingPathComponent("book.epub"))
        try markEncrypted(["a.txt"], in: package.appendingPathComponent("book.epub"))
        for (name, text) in [
            ("bookInfo.json", "{\"title\":\"T\"}"), ("content.md", "plain words"), ("content.md.edited-1", "plain words"),
            ("contentIndex.json", "{\"headings\":[\"Zebra\"]}"), (".unprotecting-ABC", "the whole book, plain")
        ] {
            try Data(text.utf8).write(to: package.appendingPathComponent(name))
        }
        return package
    }

    /// A protected book's backup holds neither its derived text nor a password removal's plain copy;
    /// the same files around an unprotected book are backed up (bar the plain copy, which never is).
    func testAProtectedBooksDerivedTextAndPlainCopyAreNotBackedUp() throws {
        let sandbox = try makeSandboxDirectory("store-backup-protected")
        let (backup, _) = makeBackup(sandbox)
        let locked = try makeProtectedPackage(in: sandbox)
        for name in [PackageFileNames.pictureDescriptionsFileName, PackageFileNames.transcriptFileName,
                     PackageFileNames.transcriptBeforeCleanupFileName] {
            try Data("A different plain copy".utf8).write(to: locked.appendingPathComponent(name))
        }
        let result = try backup.back(up: locked, bookID: bookID)
        XCTAssertEqual(result.manifest.files.map(\.path), ["book.epub", "bookInfo.json"])

        // The control: with no password the derived text goes, so the omission above is the protection's.
        let plain = try makePackage(in: sandbox)
        try Data("{}".utf8).write(to: plain.appendingPathComponent("contentIndex.json"))
        try Data("x".utf8).write(to: plain.appendingPathComponent(".unprotecting-ABC"))
        let other = try backup.back(up: plain, bookID: UUID())
        XCTAssertEqual(other.manifest.files.map(\.path), ["book.epub", "bookInfo.json", "content.md", "contentIndex.json"])
    }

    /// A protected book can already have a name beginning with content.md.
    /// Only the encrypted source named in its record may take that exception
    /// (B141). An extra copy of the plain text must still stay here.
    func testProtectedBookKeepsOnlyItsRecordedSourceBesideTheRecord() throws {
        let sandbox = try makeSandboxDirectory("protected-content-md")
        let package = try makeProtectedPackage(in: sandbox)
        let source = package.appendingPathComponent("content.md.original.epub")
        try FileManager.default.moveItem(at: package.appendingPathComponent("book.epub"), to: source)
        let book = Book(id: bookID, title: "Minutes", format: .epub, filePath: source.path,
                        md5Hash: "minutes", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
        for name in ["content.md.backup.txt", EditedTextTravel.fileName] {
            try Data("private text".utf8).write(to: package.appendingPathComponent(name))
        }

        let (backup, _) = makeBackup(sandbox)
        let result = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(result.manifest.files.map(\.path), ["bookInfo.json", source.lastPathComponent])
        XCTAssertEqual(result.manifest.contentPath, source.lastPathComponent)
        XCTAssertEqual(try StoreBackup.files(of: package, source: source.lastPathComponent).map(\.path),
                       result.manifest.files.map(\.path))
    }

    /// 0.6.10 omitted a protected source from its backup. On seeing
    /// Remove Password from another device, it wrote the new digest
    /// with time zero and left the encrypted file in place (B141).
    func testUpgradeDoesNotUndoPasswordRemovalWithAZeroTimePointer() async throws {
        let sandbox = try makeSandboxDirectory("protected-missed-update")
        let (backup, _) = makeBackup(sandbox)
        let package = try makeProtectedPackage(in: sandbox)
        let name = "content.md.notes.epub"
        let local = package.appendingPathComponent(name)
        try FileManager.default.moveItem(at: package.appendingPathComponent("book.epub"), to: local)
        let encrypted = try Data(contentsOf: local)
        let oldDigest = try FileDigest.sha256(of: local)
        let omitted = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(omitted.manifest.files.map(\.path), ["bookInfo.json"])
        let book = Book(id: bookID, title: "Notes", format: .epub, filePath: local.path,
                        md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)

        // The other device now holds the plain EPUB.
        let other = sandbox.appendingPathComponent("Other.tmb")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let plain = try makeTemporaryZip(prefix: "plain", entries: ["a.txt": Data("words".utf8)])
        let bytes = try Data(contentsOf: plain)
        try FileManager.default.moveItem(at: plain, to: other.appendingPathComponent(name))
        let next = try backup.back(up: other, bookID: bookID, source: name)
        let source = try XCTUnwrap(next.manifest.files.first { $0.path == name })
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        pointer.manifest = next.manifestName
        pointer.uploaded = next.manifestName
        pointer.files.append(StorePointer.File(path: name, sha256: source.sha256, size: source.size, modified: 0, onThisDevice: true))
        try StoreFetch.write(pointer, in: package)

        XCTAssertEqual(StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: next.manifestName,
                                        held: next.manifestName, source: name), .holdsAnotherVersion)
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        let update = try await fetch.update(package: package, to: next.manifestName, takesDerivedText: false)
        XCTAssertTrue(update.changedContent)
        XCTAssertEqual(try Data(contentsOf: local), bytes)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(PackageFileNames.keptDownloadPrefix + oldDigest)), encrypted)
        let check = try backup.back(up: package, bookID: bookID, source: name)
        XCTAssertEqual(check.manifestName, next.manifestName)
        XCTAssertEqual(check.manifest.files.first { $0.path == name }?.sha256, source.sha256)
    }

    /// 0.6.10 can back up a companion and rewrite the pointer without
    /// even the zero-time entry for the protected file still on disk.
    private func forgottenSource(in sandbox: URL, backup: StoreBackup) throws -> URL {
        let older = try makeProtectedPackage(in: sandbox)
        let locked = older.appendingPathComponent("content.md.notes.epub")
        try FileManager.default.moveItem(at: older.appendingPathComponent("book.epub"), to: locked)
        let book = Book(id: bookID, title: "Notes", format: .epub, filePath: locked.path,
                        md5Hash: "notes", tmbDirectoryName: older.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: older)

        // With no source hint the protected-book filter gives us the
        // same manifest and pointer as 0.6.10.
        // A numeric page map still travels. Picture descriptions are
        // now private, so they cannot stand for this companion.
        let pages = "notes.apnx"
        try Data([0, 2, 4]).write(to: older.appendingPathComponent(pages))
        let omitted = try backup.back(up: older, bookID: bookID, source: SyncPlaceholder.defaultContentName)
        try backup.markUploaded(package: older, bookID: bookID, result: omitted)
        let before = try XCTUnwrap(StoreFetch.pointer(in: older))
        XCTAssertEqual(before.uploaded, omitted.manifestName)
        XCTAssertEqual(before.files.map(\.path).sorted(), ["bookInfo.json", pages].sorted())
        return locked
    }

    /// After missing Remove Password, the first upload after upgrading
    /// must not cost any device its plain edition, here or freed by Remove
    /// Download, even one that has yet to see the omission (B141).
    func testUpgradeAfterAProtectedBackupForgotTheSourcePreservesBothEditions() async throws {
        for away in [false, true] {
            let sandbox = try makeSandboxDirectory("protected-forgotten-source")
            let (backup, drive) = makeBackup(sandbox)
            let name = "content.md.notes.epub"
            let pages = "notes.apnx"

            // The first device published the plain file.
            let current = sandbox.appendingPathComponent("Current.tmb")
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
            let file = current.appendingPathComponent(name)
            let plain = try makeTemporaryZip(prefix: "plain", entries: ["a.txt": Data("words".utf8)])
            try FileManager.default.moveItem(at: plain, to: file)
            let bytes = try Data(contentsOf: file)
            let book = Book(id: bookID, title: "Notes", format: .epub, filePath: file.path,
                            md5Hash: "notes", tmbDirectoryName: current.lastPathComponent)
            try book.makeBookInfo().saveRecord(to: current)
            let removed = try backup.back(up: current, bookID: bookID, source: name)
            try backup.markUploaded(package: current, bookID: bookID, result: removed)
            if away {
                let removal = StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                _ = try await removal.removeDownload(of: current, bookID: bookID, mayDownload: true)
                for item in try drive.list(backup.folder.bookFolder(bookID)) { drive.setNotDownloaded(item.name, false) }
            }

            let locked = try forgottenSource(in: sandbox, backup: backup)
            let older = locked.deletingLastPathComponent()
            let encrypted = try Data(contentsOf: locked)
            let upgraded = try backup.back(up: older, bookID: bookID, source: name)
            XCTAssertEqual(upgraded.manifest.contentPath, name)
            try backup.markUploaded(package: older, bookID: bookID, result: upgraded)
            let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)

            // A failed safety copy must leave the book and pointer in place.
            let saved = PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: locked))
            let kept = current.appendingPathComponent(saved)
            try Data("A different file".utf8).write(to: kept)
            do {
                _ = try await fetch.update(package: current, to: upgraded.manifestName, takesDerivedText: false)
                XCTFail("the encrypted file was passed over without a recoverable copy")
            } catch is StoreFetch.UpdateDeferred {}
            XCTAssertEqual(StoreFetch.pointer(in: current)?.manifest, removed.manifestName)
            try FileManager.default.removeItem(at: kept)

            // Nothing tells which edition is newer, so the plain one stays the book.
            _ = try await fetch.update(package: current, to: upgraded.manifestName, takesDerivedText: false)
            XCTAssertEqual(StoreFetch.isMissingFiles(current), away)
            if away { try await fetch.fetch(package: current) }
            let copies = try FileManager.default.contentsOfDirectory(atPath: current.path).filter(PackageFileNames.isKeptDownload)
            XCTAssertEqual(copies, [saved])
            XCTAssertEqual(try Data(contentsOf: kept), encrypted)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(try Data(contentsOf: current.appendingPathComponent(pages)), Data([0, 2, 4]))

            // It goes back up, and the upgraded device keeps its own file beside it.
            let repair = try backup.back(up: current, bookID: bookID, source: name)
            _ = try await fetch.update(package: older, to: repair.manifestName, takesDerivedText: false)
            XCTAssertEqual(try Data(contentsOf: locked), bytes)
            XCTAssertEqual(try Data(contentsOf: older.appendingPathComponent(saved)), encrypted)
        }
    }

    /// A protected file that replaces an ordinary one was not passed over
    /// by an older TextMouth. It keeps the mark that lets every device
    /// take it (B141).
    func testAProtectedReplacementOfAnOrdinaryFileKeepsItsMark() throws {
        let sandbox = try makeSandboxDirectory("protected-replacement")
        let (backup, _) = makeBackup(sandbox)
        let package = try makePackage(in: sandbox), name = "content.md.notes.epub"
        let first = try backup.back(up: package, bookID: bookID)
        try backup.markUploaded(package: package, bookID: bookID, result: first)
        try deleteInTextMouth(["book.epub"], replacedBy: name, in: package)
        let locked = try makeProtectedPackage(in: sandbox).appendingPathComponent("book.epub")
        try FileManager.default.moveItem(at: locked, to: package.appendingPathComponent(name))

        let sent = try backup.back(up: package, bookID: bookID, source: name).manifestName
        let stored = try Data(contentsOf: backup.folder.bookFolder(bookID).appendingPathComponent(sent))
        let entry = try SyncFormats.decodeManifest(stored, named: sent).files.first { $0.path == name }
        XCTAssertEqual(entry?.cacheNamedSource, true)
    }

    /// If a replacement arrives first, a missing pointer entry does not
    /// mean Remove Download. Install the book here and keep the unverified
    /// source even if the update stops after installing the new file.
    func testRenamedReplacementReachesADeviceWhoseProtectedBackupForgotTheSource() async throws {
        let sandbox = try makeSandboxDirectory("protected-forgotten-replacement")
        let (backup, _) = makeBackup(sandbox)
        let old = try forgottenSource(in: sandbox, backup: backup)
        let peer = old.deletingLastPathComponent()
        let encrypted = try Data(contentsOf: old)
        let name = "notes.txt"
        let current = try makePackage(in: sandbox)
        let file = current.appendingPathComponent(name)
        try FileManager.default.moveItem(at: current.appendingPathComponent("book.epub"), to: file)
        let book = Book(id: bookID, title: "Notes", format: .txt, filePath: file.path,
                        md5Hash: "notes", tmbDirectoryName: current.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: current)
        let replacement = try backup.back(up: current, bookID: bookID, source: name)
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)

        let kept = peer.appendingPathComponent(PackageFileNames.keptDownloadPrefix + (try FileDigest.sha256(of: old)))
        try Data("A different file".utf8).write(to: kept)
        do {
            _ = try await fetch.update(package: peer, to: replacement.manifestName, takesDerivedText: false,
                                       source: old.lastPathComponent)
            XCTFail("a conflicting kept copy must leave the old source in place")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(try Data(contentsOf: old), encrypted)
        XCTAssertEqual(try Data(contentsOf: peer.appendingPathComponent(name)), try Data(contentsOf: file))
        try FileManager.default.removeItem(at: kept)

        let update = try await fetch.update(package: peer, to: replacement.manifestName, takesDerivedText: false)
        XCTAssertTrue(update.changedContent)
        XCTAssertEqual(update.contentPath, name)
        XCTAssertFalse(StoreFetch.isMissingFiles(peer))
        XCTAssertEqual(try Data(contentsOf: kept), encrypted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: peer.appendingPathComponent(name)), try Data(contentsOf: file))
    }

    /// A delayed 0.6.10 backup contains the record alone. This is
    /// neither a deletion of the protected file nor a reason to lose
    /// the blob after Remove Download, even after Replace Existing.
    func testProtectedSourceOmittedByAnOlderBackupSurvivesReplacement() async throws {
        for replaced in [false, true] {
            let sandbox = try makeSandboxDirectory("protected-omitted-source")
            let (backup, drive) = makeBackup(sandbox)
            let package = try makeProtectedPackage(in: sandbox)
            let old = package.appendingPathComponent("content.md.notes.epub")
            try FileManager.default.moveItem(at: package.appendingPathComponent("book.epub"), to: old)
            let omitted = try backup.back(up: package, bookID: bookID)
            XCTAssertEqual(omitted.manifest.files.map(\.path), ["bookInfo.json"])

            let file = replaced ? package.appendingPathComponent(FileImportService.stagedFileName(for: old)) : old
            if replaced { try FileManager.default.moveItem(at: old, to: file) }
            let bytes = try Data(contentsOf: file)
            let book = Book(id: bookID, title: "Notes", format: .epub, filePath: file.path,
                            md5Hash: "notes", tmbDirectoryName: package.lastPathComponent)
            try book.makeBookInfo().saveRecord(to: package)
            let sent = try backup.back(up: package, bookID: bookID, source: file.lastPathComponent)
            try backup.markUploaded(package: package, bookID: bookID, result: sent)
            let removal = StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            _ = try await removal.removeDownload(of: package, bookID: bookID, mayDownload: true)
            for item in try drive.list(backup.folder.bookFolder(bookID)) { drive.setNotDownloaded(item.name, false) }

            let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            _ = try await fetch.update(package: package, to: omitted.manifestName, takesDerivedText: false)
            XCTAssertTrue(StoreFetch.isMissingFiles(package))
            let fetched = try await fetch.fetch(package: package)
            XCTAssertEqual(fetched, file.lastPathComponent)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            let repaired = try backup.back(up: package, bookID: bookID, source: file.lastPathComponent)
            XCTAssertEqual(repaired.manifest.files.map(\.path), [file.lastPathComponent, "bookInfo.json"].sorted())
        }
    }

    /// The copies a device keeps for itself never go into the manifest (question 53 of November 30): the
    /// descriptions a describing run replaced, and the copies kept of a transcript, of descriptions, and of an
    /// edit history it could not use. A new copy is no change to the book; the files beside them travel.
    func testTheCopiesADeviceKeepsForItselfAreLeftOut() throws {
        let sandbox = try makeSandboxDirectory("store-backup-device-copies")
        let package = try makePackage(in: sandbox)
        try FileManager.default.createDirectory(
            at: package.appendingPathComponent(AudioEditPackage.folderName), withIntermediateDirectories: true
        )
        let unusable = LibraryIndexQuarantine.nameMarker + "20261130T120000Z"
        let history = AudioEditPackage.folderName + "/" + AudioEditPackage.historyFileName
        let travelling = [
            TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.transcriptFileName,
            TextMouthPaths.transcriptBeforeCleanupFileName, history,
        ]
        let copies = [
            TextMouthPaths.pictureDescriptionsBeforeDescribingFileName, TextMouthPaths.pictureDescriptionsFileName + unusable,
            TextMouthPaths.transcriptFileName + unusable, history + unusable,
        ]
        for name in travelling + copies {
            try Data("{}".utf8).write(to: package.appendingPathComponent(name))
        }
        let (backup, _) = makeBackup(sandbox)
        let result = try backup.back(up: package, bookID: bookID)
        let paths = Set(result.manifest.files.map(\.path))
        XCTAssertEqual(paths.intersection(copies).sorted(), [], "a device's own copy went into the manifest")
        XCTAssertEqual(paths.intersection(travelling).sorted(), travelling.sorted(), "a file of the book was left out")

        // Describing the book again writes a new copy of the descriptions it replaced: the book has not changed.
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        try Data("{\"described\":\"before\"}".utf8).write(
            to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsBeforeDescribingFileName)
        )
        XCTAssertFalse(StoreBackup.looksChanged(package, since: pointer), "a device's own copy counted as a change")
    }

    /// An app stopped as it saves leaves the save's temporary file in the package. The record's isn't hidden, so it
    /// passed for a file of the book, and the ones of the headings and of the edited text hold a protected book's words.
    /// None goes up, and one an older TextMouth sent leaves the book with its next version.
    func testTheTemporaryFileOfAStoppedSaveIsLeftOut() throws {
        let sandbox = try makeSandboxDirectory("store-backup-stopped-save")
        let package = try makeProtectedPackage(in: sandbox)
        let (backup, _) = makeBackup(sandbox)
        let temporary = ["bookInfo.json", "contentIndex.json", EditedTextTravel.fileName, StorePointer.fileName].map { $0 + ".sb-42f471cf-2CWLTV" }
            + [".dat.nosync1F4C.AbC123"]
        for name in temporary { try Data("half a sa".utf8).write(to: package.appendingPathComponent(name)) }
        let sent = try backUp(package, with: backup)
        XCTAssertEqual(sent.manifest.files.map(\.path), ["book.epub", "bookInfo.json"])
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)

        // As an older TextMouth's pointer lists it, on the device that sent it and on one that downloaded it.
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        let file = package.appendingPathComponent(temporary[0])
        pointer.files.append(StorePointer.File(
            path: temporary[0], sha256: try FileDigest.sha256(of: file), size: StoreBackup.size(of: file),
            modified: StoreFetch.modified(file), onThisDevice: true
        ))
        try StoreFetch.write(pointer, in: package)
        XCTAssertEqual(look(at: package, after: sent, with: backup), .changed)
        XCTAssertEqual(try backup.back(up: package, bookID: bookID).manifest.files.map(\.path), ["book.epub", "bookInfo.json"])
    }

    // MARK: - A damaged copy (B259)

    /// A book that went up from its package, with the folder it went to.
    private struct SentBook {
        var backup: StoreBackup
        var drive: SyncTestDrive
        var package: URL
        /// Where the package has the book's own file, and where the sync folder does.
        var own, blob: URL
        /// What both hold.
        var whole: Data
        /// Asks for the look at the copy; a download may start where `mayFetch` is true, of up to `room` bytes.
        @discardableResult
        func look(for bookID: UUID, mayFetch: Bool = true, room: Int64 = .max) async throws -> Bool {
            try await backup.sendDamagedFilesAgain(of: package, bookID: bookID) { mayFetch && $0 <= room }
        }
    }

    /// Backs a book up into a fresh drive in the folder `name`, with the pointer of a book that has gone up.
    private func sendBook(_ name: String) throws -> SentBook {
        let sandbox = try makeSandboxDirectory(name), whole = PowerCut.whole
        let (backup, drive) = makeBackup(sandbox)
        let package = try makePackage(in: sandbox), own = package.appendingPathComponent("book.epub")
        try whole.write(to: own)
        let result = try backup.back(up: package, bookID: bookID)
        try backup.markUploaded(package: package, bookID: bookID, result: result)
        let blob = try XCTUnwrap(result.manifest.files.first { $0.path == "book.epub" }?.blob)
        return SentBook(backup: backup, drive: drive, package: package, own: own,
                        blob: backup.folder.bookFolder(bookID).appendingPathComponent(blob), whole: whole)
    }

    /// The device that has a book whole sends its file again where the copy in the folder is damaged: cut short, empty, or
    /// longer, on this device or in iCloud Drive alone, where the copies are once they have gone up. Then another device
    /// that holds nothing of the book can download it; and nothing goes up twice.
    func testADamagedCopyIsSentAgain() async throws {
        for (number, damage) in [PowerCut.whole.prefix(8_192), Data(), PowerCut.whole + Data("more".utf8)].enumerated() {
            for isEvicted in [false, true] {
                let book = try sendBook("damaged-copy-\(number)-\(isEvicted)")
                let names = try FileManager.default.contentsOfDirectory(atPath: book.blob.deletingLastPathComponent().path).sorted()
                try await book.look(for: bookID)
                XCTAssertEqual(book.drive.readLimits.count, 0, "a whole copy is read for nothing")
                try damage.write(to: book.blob)
                book.drive.setArrivesWhenRead(true)
                if isEvicted { book.drive.setNotDownloaded(book.blob.lastPathComponent) }

                for _ in 0..<2 { try await book.look(for: bookID) }

                XCTAssertEqual(try Data(contentsOf: book.blob), book.whole)
                XCTAssertEqual(book.drive.copiedNames.filter { $0 == book.blob.lastPathComponent }.count, 2, "at first, and once again")
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: book.blob.deletingLastPathComponent().path).sorted(), names)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: book.backup.staging.path), [], "left in staging")
            }
        }
    }

    /// Every other device finds a book's files by the manifest alone. So a damaged one is written again as it was, by any
    /// device whose pointer tells what it said: the one that sent the book, or one that has only its place in the library
    /// since Remove Download. Then a device that never had the book can download it (FU128).
    func testADamagedManifestIsWrittenAgain() async throws {
        for (opening, isFreed) in [("book.epub", false), ("notes.txt", false), ("book.epub", true), ("notes.txt", true)] {
            let told = "\(opening), \(isFreed)", sandbox = try makeSandboxDirectory("damaged-manifest"), (backup, drive) = makeBackup(sandbox)
            var package = try makePackage(in: sandbox)
            // Which of several files opens the book, the manifest says and the pointer doesn't.
            if opening != "book.epub" { try Data("Notes.".utf8).write(to: package.appendingPathComponent(opening)) }
            let sent = try backup.back(up: package, bookID: bookID, source: opening)
            try backup.markUploaded(package: package, bookID: bookID, result: sent)
            let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            /// The package of a device that downloads the book for the first time.
            func downloaded(_ name: String) async throws -> URL {
                let place = sandbox.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                try StoreFetch.write(StorePointer(formatVersion: 1, storeID: backup.storeID, bookID: bookID, manifest: sent.manifestName, files: []), in: place)
                try await fetch.fetch(package: place)
                return place
            }
            if isFreed {
                package = try await downloaded("Freed.tmb")
                let removal = StoreRemoval(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
                _ = try await removal.removeDownload(of: package, bookID: bookID, mayDownload: true)
            }
            let manifest = backup.folder.bookFolder(bookID).appendingPathComponent(sent.manifestName), whole = try Data(contentsOf: manifest)
            try whole.prefix(40).write(to: manifest)
            drive.setNotDownloaded(sent.manifestName)
            drive.setArrivesWhenRead(true)

            let relies = try await backup.sendDamagedFilesAgain(of: package, bookID: bookID) { _ in true }

            XCTAssertTrue(relies, told)
            XCTAssertEqual(try Data(contentsOf: manifest), whole, told)
            guard try Data(contentsOf: manifest) == whole else { continue }
            let later = try await downloaded("Later.tmb")
            XCTAssertEqual(try String(contentsOf: later.appendingPathComponent("book.epub"), encoding: .utf8), "Chapter one.", told)
        }
    }

    /// A manifest stays as it is where the listing was behind and it is whole after all; and where the pointer doesn't know
    /// all that it said, as of one that a later TextMouth made.
    func testAManifestThatIsWholeOrUnknownIsLeftAlone() async throws {
        let sandbox = try makeSandboxDirectory("doubtful-manifest"), (backup, drive) = makeBackup(sandbox), package = try makePackage(in: sandbox)
        let sent = try backup.back(up: package, bookID: bookID), folder = backup.folder.bookFolder(bookID)
        drive.setListedSize(3, of: sent.manifestName)
        let copied = drive.copiedNames
        let relies = try await backup.sendDamagedFilesAgain(of: package, bookID: bookID) { _ in true }
        XCTAssertFalse(relies, "the listing can't be relied on")
        XCTAssertEqual(drive.copiedNames, copied)

        var later = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(sent.manifestName))) as? [String: Any])
        later["madeByALaterVersion"] = true
        let data = try JSONSerialization.data(withJSONObject: later), name = StoreBackup.manifestName(for: data)
        try data.prefix(40).write(to: folder.appendingPathComponent(name))
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        pointer.manifest = name
        try StoreFetch.write(pointer, in: package)
        _ = try await backup.sendDamagedFilesAgain(of: package, bookID: bookID) { _ in true }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(name)), data.prefix(40))
    }

    /// A copy isn't damaged that has no size to go by, that is on its way up, that can't be read or may not be downloaded
    /// now, or whose size in the listing was behind: each stays exactly the file it was, whatever it holds.
    func testACopyThatIsntKnownToBeDamagedIsNeverWrittenOver() async throws {
        let cutShort = PowerCut.whole.prefix(8_192)
        /// What stands in the way, whether the look then ends with an error, and whether the copy is whole.
        let cases: [(name: String, prepare: (SentBook, String) -> Void, throwsError: Bool, isWhole: Bool, mayFetch: Bool)] = [
            ("no size", { $0.drive.setListedSize(nil, of: $1) }, false, false, true),
            ("uploading", { $0.drive.setUpload(.uploading, forName: $1) }, false, false, true),
            ("a stalled download", { $0.drive.setNotDownloaded($1) }, true, false, true),
            ("offline", { $0.drive.setNotDownloaded($1); $0.drive.setOffline(true) }, true, false, true),
            ("held busy", { $0.drive.setBusy($1) }, true, false, true),
            ("a costly connection", { $0.drive.setNotDownloaded($1) }, false, false, false),
            ("a listing that is behind", { $0.drive.setListedSize(3, of: $1) }, false, true, true),
        ]
        for (number, wanted) in cases.enumerated() {
            let book = try sendBook("doubtful-copy-\(number)")
            if !wanted.isWhole { try cutShort.write(to: book.blob) }
            let before = try Data(contentsOf: book.blob)
            wanted.prepare(book, book.blob.lastPathComponent)

            var failure: Error?, relies = true
            do { relies = try await book.look(for: bookID, mayFetch: wanted.mayFetch) } catch { failure = error }

            XCTAssertEqual(failure != nil, wanted.throwsError, wanted.name)
            XCTAssertEqual(relies, !wanted.isWhole, "\(wanted.name): whether the listing can be relied on")
            XCTAssertEqual(try Data(contentsOf: book.blob), before, wanted.name)
            XCTAssertEqual(book.drive.copiedNames.filter { $0 == book.blob.lastPathComponent }.count, 1, "\(wanted.name): sent again")
        }
    }

    /// The room for a download is asked for by the whole file's size: the listed one is the size in doubt.
    func testADoubtfulCopyIsDownloadedOnlyWithRoomForTheWholeFile() async throws {
        let book = try sendBook("doubtful-room")
        try book.whole.prefix(8_192).write(to: book.blob)
        book.drive.setNotDownloaded(book.blob.lastPathComponent)
        book.drive.setArrivesWhenRead(true)

        try await book.look(for: bookID, room: Int64(book.whole.count) - 1)
        XCTAssertEqual(book.drive.readLimits.count, 0)
        try await book.look(for: bookID, room: Int64(book.whole.count))
        XCTAssertEqual(try Data(contentsOf: book.blob), book.whole)
    }

    /// Only the bytes that a copy is named by take its place. This device's file, changed since, never does: neither one
    /// whose size and time tell of the change, nor one that has kept both; nor the file of a book of another sync folder. One
    /// that is gone here is no error, or every backup would look again.
    func testAFileChangedHereNeverTakesTheDamagedCopysPlace() async throws {
        for change in ["edited", "edited with its time kept", "gone", "another folder's"] {
            let book = try sendBook("changed-here-\(change.count)")
            let cutShort = book.whole.prefix(8_192)
            try cutShort.write(to: book.blob)
            var other = book
            switch change {
            case "edited":
                try Data("A person's own edit.".utf8).write(to: book.own)
            case "edited with its time kept":
                let known = try XCTUnwrap(StoreFetch.pointer(in: book.package)?.files.first { $0.path == "book.epub" })
                let date = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: book.own.path)[.modificationDate] as? Date)
                try Data(book.whole.reversed()).write(to: book.own)
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: book.own.path)
                XCTAssertTrue(StoreBackup.isAsRecorded(book.own, by: known), "only the checksum tells")
            case "gone":
                try FileManager.default.removeItem(at: book.own)
            default:
                other.backup = StoreBackup(folder: book.backup.folder, storeID: UUID(), staging: book.backup.staging)
            }
            try await other.look(for: bookID)
            XCTAssertEqual(try Data(contentsOf: book.blob), cutShort, change)
        }
    }

    /// The audio an edit was still writing beside a track when the app stopped is left out: it is as large as the book,
    /// and every device would have downloaded it.
    func testTheHalfWrittenAudioOfAStoppedEditIsLeftOut() {
        let name = "\(UUID().uuidString).editing.m4a"
        XCTAssertTrue(StoreBackup.isLeftOut("audio/." + name))
        XCTAssertTrue(StoreBackup.isLeftOut("." + name))
        XCTAssertFalse(StoreBackup.isLeftOut(name), "a book's own file can be named by a UUID")
        XCTAssertFalse(StoreBackup.isLeftOut(".cover.jpg"))
    }

    /// The plain copy of a password removal is left out wherever it sits, so a sync during the removal never copies it.
    func testThePlainCopyOfAPasswordRemovalIsLeftOut() {
        XCTAssertTrue(StoreBackup.isLeftOut(".unprotecting-8F2C"))
        XCTAssertTrue(StoreBackup.isLeftOut("sub/.unprotecting-8F2C"))
        XCTAssertFalse(StoreBackup.isLeftOut("book.epub"))
    }

    /// A backup into a fresh sandbox drive.
    private func makeBackup(_ sandbox: URL) -> (backup: StoreBackup, drive: SyncTestDrive) {
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        return (StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("Staging", isDirectory: true)), drive)
    }

    /// A store in `sandbox` that is reached as the Mac reaches the listener's sync folder. A backup never opens the bookmark.
    private func makeRealBackup(_ sandbox: URL) -> StoreBackup {
        let folder = SyncFolder(root: sandbox.appendingPathComponent("cloud", isDirectory: true), access: PlainSyncFolderAccess(bookmark: Data()))
        return StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("Staging", isDirectory: true))
    }

    /// Locks `file` as the Finder does, until the test ends: nothing locked in `sandbox` could be deleted.
    private func lock(_ file: URL, in sandbox: URL) throws {
        addTeardownBlock { SavedFile.unlockAll(in: sandbox) }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
    }

    /// The names of everything in the folder at `url`, hidden names too, in order.
    private func everyName(in url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    /// The names of the files of a drive's folder.
    private func names(_ drive: SyncTestDrive, _ url: URL) throws -> [String] {
        try drive.list(url).map(\.name)
    }

    /// Blobs are named by SHA-256; the manifest lists content, record and other, and nothing else.
    func testBackupWritesBlobsAndAManifest() throws {
        let sandbox = try makeSandboxDirectory("store-backup")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        let result = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(result.manifest.files.map(\.path), ["book.epub", "bookInfo.json", "content.md"])
        XCTAssertEqual(result.manifest.files.map(\.role), ["content", "record", "other"])
        for file in result.manifest.files {
            XCTAssertTrue(SyncNames.isDigest(file.sha256))
            XCTAssertTrue(file.blob.hasPrefix(file.sha256))
        }
        let digest = try FileDigest.sha256(of: package.appendingPathComponent("book.epub"))
        XCTAssertEqual(result.manifest.files[0].sha256, digest)
        XCTAssertEqual(result.manifest.files[0].blob, digest + ".epub")
        let stored = try names(drive, backup.folder.bookFolder(bookID))
        XCTAssertTrue(stored.contains(digest + ".epub"))
        XCTAssertTrue(stored.contains(result.manifestName))
        XCTAssertEqual(stored.count, 4, "three blobs and a manifest")
    }

    /// The pointer names the manifest and the files, and is not itself in the manifest.
    func testPointerIsWrittenAndLeftOutOfTheManifest() throws {
        let sandbox = try makeSandboxDirectory("store-backup-pointer")
        let package = try makePackage(in: sandbox)
        let (backup, _) = makeBackup(sandbox)
        let result = try backup.back(up: package, bookID: bookID)
        let pointer = try SyncValueCoding.makeDecoder().decode(StorePointer.self, from: Data(contentsOf: package.appendingPathComponent(StorePointer.fileName)))
        XCTAssertEqual(pointer.manifest, result.manifestName)
        XCTAssertNil(pointer.uploaded)
        XCTAssertTrue(pointer.files.allSatisfy(\.onThisDevice))
        // A second backup: the pointer is not a file of the manifest, so the manifest is the same.
        let again = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(again.manifestName, result.manifestName)
    }

    /// A blob already there isn't copied again, and a second backup copies nothing.
    func testNothingIsCopiedTwice() throws {
        let sandbox = try makeSandboxDirectory("store-backup-twice")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        let first = try backup.back(up: package, bookID: bookID)
        XCTAssertGreaterThan(first.bytesCopied, 0)
        let copiedBefore = drive.copiedNames.count
        let second = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(second.bytesCopied, 0)
        XCTAssertEqual(drive.copiedNames.count, copiedBefore)
        // The same text in another book is the same blob.
        let other = UUID()
        let copy = try makePackage(in: try makeSandboxDirectory("store-backup-copy"))
        _ = try backup.back(up: copy, bookID: other)
        XCTAssertEqual(try names(drive, backup.folder.bookFolder(other)).filter { $0.hasSuffix(".epub") }.count, 1)
    }

    /// An edited file gets a new blob and manifest, and the old ones stay (nothing is written over).
    func testAnEditMakesNewFilesAndKeepsTheOld() throws {
        let sandbox = try makeSandboxDirectory("store-backup-edit")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        let first = try backup.back(up: package, bookID: bookID)
        try Data("Chapter one, edited.".utf8).write(to: package.appendingPathComponent("book.epub"))
        let second = try backup.back(up: package, bookID: bookID)
        XCTAssertNotEqual(first.manifestName, second.manifestName)
        let stored = try names(drive, backup.folder.bookFolder(bookID))
        XCTAssertTrue(stored.contains(first.manifestName))
        XCTAssertTrue(stored.contains(second.manifestName))
    }

    // MARK: - A file deleted while the copy uploads (B38)

    /// Backs `package` up, lets `change` happen while the copy uploads, and records the copy.
    private func backUp(_ package: URL, with backup: StoreBackup, changing change: () throws -> Void = {}) throws -> StoreBackupResult {
        let sent = try backup.back(up: package, bookID: bookID)
        try change()
        try backup.markUploaded(package: package, bookID: bookID, result: sent)
        return sent
    }

    /// What the next scan finds of `package`, whose version `sent` is the one recorded.
    private func look(at package: URL, after sent: StoreBackupResult, with backup: StoreBackup) -> StoreBackupLook {
        StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName, held: sent.manifestName)
    }

    /// A file that TextMouth deletes while the book's copy uploads is a deletion made here, as at any other time: the
    /// book's next version goes up without it. Taken for a file that is away, it held back every upload of the book, and
    /// the next download brought it back.
    func testAFileDeletedWhileTheCopyUploadsIsDeletedInTheNextVersion() throws {
        let sandbox = try makeSandboxDirectory("store-backup-deleted-meanwhile")
        let package = try makePackage(in: sandbox)
        let (backup, _) = makeBackup(sandbox)
        // Two files that travel beside the book, and one of a book of two files.
        let names = [TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.transcriptFileName, "second.epub"]
        for name in names { try Data(name.utf8).write(to: package.appendingPathComponent(name)) }
        for name in names {
            let sent = try backUp(package, with: backup) { try deleteInTextMouth([name], in: package) }
            XCTAssertTrue(sent.manifest.files.contains { $0.path == name }, "\(name) went up before it was deleted")
            XCTAssertFalse(StoreFetch.isMissingFiles(package), "\(name) is deleted, not away")
            XCTAssertEqual(look(at: package, after: sent, with: backup), .changed, name)
            let next = try backUp(package, with: backup)
            XCTAssertFalse(next.manifest.files.contains { $0.path == name }, "\(name) is still in the next version")
            XCTAssertEqual(look(at: package, after: next, with: backup), .unchanged, name)
            XCTAssertNil(StoreFetch.pointer(in: package)?.deleted, "\(name) is sent, so its note has done its work")
        }
    }

    /// A track that TextMouth failed to delete is still there and isn't noted, even while only the copy on its way up lists
    /// it. Should it go missing after that, it is away, and not deleted (B203).
    func testATrackThatCouldNotBeDeletedIsNotNoted() throws {
        let sandbox = try makeSandboxDirectory("store-backup-failed-deletion")
        let package = try makePackage(in: sandbox), track = package.appendingPathComponent("second.epub")
        let (backup, _) = makeBackup(sandbox)
        _ = try backUp(package, with: backup)
        try Data("Chapter two.".utf8).write(to: track)
        _ = try backUp(package, with: backup) {
            StoreFetch.noteDeleted(["second.epub"], in: package)
            try FileManager.default.removeItem(at: track)
        }
        XCTAssertNil(StoreFetch.pointer(in: package)?.deleted)
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
    }

    /// A track that TextMouth deleted, and that is there again when the next copy begins, can go missing like any other
    /// while that copy uploads: it is away then, and not deleted (B203).
    func testADeletionThatWasUndoneIsForgotten() async throws {
        let sandbox = try makeSandboxDirectory("store-backup-undone-deletion")
        let package = try makePackage(in: sandbox), track = package.appendingPathComponent("second.epub")
        let (backup, _) = makeBackup(sandbox)
        try Data("Chapter two.".utf8).write(to: track)
        _ = try backUp(package, with: backup)
        try deleteInTextMouth(["second.epub"], in: package)
        let edited = Data("Chapter two, edited.".utf8)
        try edited.write(to: track)
        _ = try backUp(package, with: backup) { try FileManager.default.removeItem(at: track) }
        XCTAssertNil(StoreFetch.pointer(in: package)?.deleted)
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        try await StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging).fetch(package: package)
        XCTAssertEqual(try? Data(contentsOf: track), edited)
    }

    /// The text read out of the book is deleted and written again by Redo Text Extraction. A copy recorded in
    /// between leaves the book whole, with nothing to upload.
    func testTextDeletedWhileTheCopyUploadsLeavesTheBookWhole() throws {
        let sandbox = try makeSandboxDirectory("store-backup-text-meanwhile")
        let package = try makePackage(in: sandbox)
        let (backup, _) = makeBackup(sandbox)
        let sent = try backUp(package, with: backup) {
            try FileManager.default.removeItem(at: package.appendingPathComponent(TextMouthPaths.contentMarkdownFileName))
        }
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
    }

    /// An audio edit can save the book under another format's name while its copy uploads, and Replace Existing can
    /// bring a file of another name. The new file is the next version, and the old one is not away.
    func testABookFileRenamedWhileTheCopyUploadsReplacesTheOldOne() throws {
        for (old, new) in [("book.epub", "book.html"), ("content.md.notes.txt", "notes.txt")] {
            let sandbox = try makeSandboxDirectory("store-backup-renamed-meanwhile")
            let package = try makePackage(in: sandbox)
            let first = package.appendingPathComponent(old), second = package.appendingPathComponent(new)
            if old != "book.epub" { try FileManager.default.moveItem(at: package.appendingPathComponent("book.epub"), to: first) }
            let (backup, _) = makeBackup(sandbox)
            let sent = try backup.back(up: package, bookID: bookID, source: old)
            XCTAssertEqual(sent.manifest.contentPath, old)
            try Data("Chapter one, edited.".utf8).write(to: second)
            try deleteInTextMouth([old], replacedBy: new, in: package)
            try backup.markUploaded(package: package, bookID: bookID, result: sent)
            XCTAssertFalse(StoreFetch.isMissingFiles(package), "\(old) was replaced, and is not away")
            XCTAssertEqual(
                StoreBackup.look(at: package, bookID: bookID, storeID: backup.storeID, recorded: sent.manifestName,
                                 held: sent.manifestName, source: new), .changed, old
            )
            let next = try backup.back(up: package, bookID: bookID, source: new)
            XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.path), [new])
        }
    }

    /// A book whose only file is deleted while its copy uploads has no next version: sent without the file, it would
    /// take the book from every device. The file is away instead, so a download brings it back.
    func testABookThatLosesItsOnlyFileWhileTheCopyUploadsCanBeDownloadedAgain() async throws {
        let sandbox = try makeSandboxDirectory("store-backup-lost-meanwhile")
        let package = try makePackage(in: sandbox)
        let file = package.appendingPathComponent("book.epub"), bytes = try Data(contentsOf: file)
        let (backup, _) = makeBackup(sandbox)
        let sent = try backUp(package, with: backup) { try FileManager.default.removeItem(at: file) }
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        try await fetch.fetch(package: package)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    /// Remove Download marks a book's own files away before it takes them, and it can stop between two. A track it
    /// has taken when the copy's upload is recorded stays away: no one deleted it, and the next version must not
    /// delete it on every device.
    func testATrackFreedWhileTheCopyUploadsIsNotTakenForDeleted() throws {
        let sandbox = try makeSandboxDirectory("store-backup-freed-meanwhile")
        let package = try makePackage(in: sandbox)
        try Data("Chapter two.".utf8).write(to: package.appendingPathComponent("book two.epub"))
        let (backup, _) = makeBackup(sandbox)
        let sent = try backUp(package, with: backup) {
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
            pointer.files = pointer.files.map { file in
                var file = file
                if file.role == "content" { file.onThisDevice = false }
                return file
            }
            try StoreFetch.write(pointer, in: package)
            try FileManager.default.removeItem(at: package.appendingPathComponent("book.epub"))
        }
        XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), ["book.epub"])
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
    }

    /// A book whose only file is gone from its package after the copy was recorded is no version to upload either:
    /// each device that took it would delete its own file. Nothing goes up, not even another change, until the
    /// package has a file of the book again.
    func testABookThatLostItsOnlyFileIsNeverUploadedWithoutIt() throws {
        let sandbox = try makeSandboxDirectory("store-backup-lost")
        let package = try makePackage(in: sandbox)
        let file = package.appendingPathComponent("book.epub"), bytes = try Data(contentsOf: file)
        let (backup, drive) = makeBackup(sandbox)
        let sent = try backUp(package, with: backup)
        let copied = drive.copiedNames
        try FileManager.default.removeItem(at: file)
        try Data("{}".utf8).write(to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        XCTAssertEqual(drive.copiedNames, copied, "nothing went up")

        try bytes.write(to: file)
        XCTAssertEqual(look(at: package, after: sent, with: backup), .changed)
        let next = try backUp(package, with: backup)
        XCTAssertEqual(next.manifest.contentPath, "book.epub")
        XCTAssertTrue(next.manifest.files.contains { $0.path == TextMouthPaths.pictureDescriptionsFileName })
    }

    /// 0.6.9 can leave a former file of the book in its package, one named like the text cache, which its pointer calls
    /// the book's. Its name comes first here, so the look for the book's files finds it and stops. It is no version of
    /// the book, though: with the real file gone, nothing goes up.
    func testAFormerFileDoesNotGoUpInPlaceOfTheLostOne() throws {
        let sandbox = try makeSandboxDirectory("store-backup-lost-beside-a-former-file")
        let package = try makePackage(in: sandbox)
        let file = package.appendingPathComponent("notes.epub"), former = package.appendingPathComponent("content.md.notes.txt")
        try FileManager.default.moveItem(at: package.appendingPathComponent("book.epub"), to: file)
        let book = Book(id: bookID, title: "T", format: .epub, filePath: file.path, md5Hash: "t", tmbDirectoryName: package.lastPathComponent)
        try book.makeBookInfo().saveRecord(to: package)
        let (backup, drive) = makeBackup(sandbox)
        _ = try backUp(package, with: backup)
        let copied = drive.copiedNames

        try Data("The first edition.".utf8).write(to: former)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        pointer.files.append(StorePointer.File(
            path: former.lastPathComponent, sha256: try FileDigest.sha256(of: former), size: 18,
            modified: StoreFetch.modified(former), onThisDevice: true
        ))
        pointer.files.sort { $0.path < $1.path }
        try StoreFetch.write(pointer, in: package)
        try FileManager.default.removeItem(at: file)
        XCTAssertTrue(StoreFetch.isMissingFiles(package))
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        XCTAssertEqual(drive.copiedNames, copied, "nothing went up")
    }

    // MARK: - A file a power cut emptied (B174)

    /// A file that a power cut left empty, or full of zeros, never goes up over the good copies, and neither does the
    /// rest of the book without it. It counts as away, though not as deleted by anyone, so a download brings it back.
    func testAFileAPowerCutEmptiedIsDownloadedAgain() async throws {
        for cut in PowerCut.toNothing {
            let sandbox = try makeSandboxDirectory("store-backup-emptied")
            let package = try makePackage(in: sandbox), file = package.appendingPathComponent("book.epub")
            try PowerCut.whole.write(to: file)
            let (backup, drive) = makeBackup(sandbox)
            let sent = try backUp(package, with: backup)
            let copied = drive.copiedNames

            try cut.strike(file)
            try Data("{}".utf8).write(to: package.appendingPathComponent(TextMouthPaths.pictureDescriptionsFileName))
            XCTAssertEqual(look(at: package, after: sent, with: backup), .changed)
            XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway, "\(cut): \($0)") }
            XCTAssertEqual(drive.copiedNames, copied, "nothing went up: \(cut)")
            XCTAssertEqual(StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path), ["book.epub"], "\(cut)")
            XCTAssertFalse(StoreFetch.wereFilesDeleted(in: package), "a device that keeps all books downloads it: \(cut)")

            let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
            try await fetch.fetch(package: package)
            XCTAssertEqual(try Data(contentsOf: file), PowerCut.whole, "\(cut)")
            let next = try backUp(package, with: backup)
            XCTAssertTrue(next.manifest.files.contains { $0.path == TextMouthPaths.pictureDescriptionsFileName }, "the other change follows: \(cut)")
            XCTAssertEqual(look(at: package, after: next, with: backup), .unchanged)
        }
    }

    /// A file that is empty by right goes up like any other: one that was so from the start, one added since, and one
    /// that then gets its first words.
    func testAFileThatIsEmptyByRightGoesUp() throws {
        let sandbox = try makeSandboxDirectory("store-backup-empty-by-right")
        let package = try makePackage(in: sandbox), empty = package.appendingPathComponent("empty.txt")
        let (backup, _) = makeBackup(sandbox)
        try Data().write(to: empty)
        XCTAssertEqual(try backUp(package, with: backup).manifest.files.filter { $0.size == 0 }.map(\.path), ["empty.txt"])

        try Data().write(to: package.appendingPathComponent("later.txt"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: empty.path)
        XCTAssertEqual(try backUp(package, with: backup).manifest.files.filter { $0.size == 0 }.map(\.path), ["empty.txt", "later.txt"])

        try Data("Words".utf8).write(to: empty)
        XCTAssertEqual(try backUp(package, with: backup).manifest.files.filter { $0.size == 0 }.map(\.path), ["later.txt"])
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
    }

    /// A file that was only zeros when it went up, as raw silence is, is no emptied one. With another date alone it is the
    /// same file: it stays here, and nothing goes up.
    func testAFileOfOnlyZerosWithAnotherDateIsAsItWas() throws {
        let sandbox = try makeSandboxDirectory("store-backup-zeros-by-right")
        let package = try makePackage(in: sandbox), silence = package.appendingPathComponent("audio/silence.pcm")
        try FileManager.default.createDirectory(at: silence.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PowerCut.zeros.left.write(to: silence)
        let (backup, drive) = makeBackup(sandbox)
        let sent = try backUp(package, with: backup), copied = drive.copiedNames

        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: silence.path)
        XCTAssertEqual(look(at: package, after: sent, with: backup), .changed)
        XCTAssertEqual(try backUp(package, with: backup).manifestName, sent.manifestName)
        XCTAssertEqual(drive.copiedNames, copied, "nothing went up")
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
    }

    /// A URL remembers the size it was asked for, and a file can be saved while the backup waits for another.
    func testAFileIsAskedForItsSizeEachTime() throws {
        let file = try makeSandboxDirectory("store-backup-size").appendingPathComponent("book.txt")
        for size in [8_192, 5_000] {
            try Data(count: size).write(to: file)
            XCTAssertEqual(StoreBackup.size(of: file), Int64(size))
        }
    }

    /// The text that a device reads out of the book for itself is only left out where a power cut emptied it: the
    /// book is all here, and the device reads it again.
    func testAnEmptiedTextOfTheDeviceItselfIsLeftOut() throws {
        let sandbox = try makeSandboxDirectory("store-backup-emptied-text")
        let package = try makePackage(in: sandbox)
        let (backup, _) = makeBackup(sandbox)
        XCTAssertTrue(try backUp(package, with: backup).manifest.files.contains { $0.path == "content.md" })
        try Data().write(to: package.appendingPathComponent("content.md"))
        try Data("Chapter one, corrected.".utf8).write(to: package.appendingPathComponent("book.epub"))
        XCTAssertEqual(try backUp(package, with: backup).manifest.files.map(\.path), ["book.epub", "bookInfo.json"])
        XCTAssertFalse(StoreFetch.isMissingFiles(package))
    }

    /// A replacement of another name that a power cut emptied doesn't take the good book from every device: the book
    /// counts as away, and a download brings the former file back.
    func testAnEmptiedReplacementOfAnotherNameNeverGoesUp() async throws {
        let sandbox = try makeSandboxDirectory("store-backup-emptied-replacement")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        _ = try backUp(package, with: backup)
        let copied = drive.copiedNames
        let replacement = sandbox.appendingPathComponent("New.tmb", isDirectory: true), file = replacement.appendingPathComponent("second edition.epub")
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        try Data().write(to: file)
        try handOn(StoreFetch.pointer(in: package), to: replacement)

        XCTAssertThrowsError(try backup.back(up: replacement, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway) }
        XCTAssertEqual(drive.copiedNames, copied, "nothing went up")
        let fetch = StoreFetch(folder: backup.folder, storeID: backup.storeID, staging: backup.staging)
        let opens = try await fetch.fetch(package: replacement)
        XCTAssertEqual(opens, "book.epub")

        // The control: one with words in it is the book's next version.
        try Data("Second edition.".utf8).write(to: file)
        try FileManager.default.removeItem(at: replacement.appendingPathComponent("book.epub"))
        try handOn(StoreFetch.pointer(in: package), to: replacement)
        XCTAssertEqual(try backup.back(up: replacement, bookID: bookID).manifest.contentPath, "second edition.epub")
    }

    /// A book without a copy yet is passed by when none of its own files holds anything. One track of several does, and a
    /// package that has none of its own is another matter.
    func testABookIsEmptiedOnlyWhenNoneOfItsOwnFilesHoldsAnything() throws {
        let package = try makePackage(in: makeSandboxDirectory("store-backup-emptied-first"))
        let book = package.appendingPathComponent("book.epub"), disc = package.appendingPathComponent("audio")
        XCTAssertFalse(StoreBackup.isEmptiedBook(package))
        for cut in PowerCut.toNothing {
            try cut.left.write(to: book)
            XCTAssertTrue(StoreBackup.isEmptiedBook(package), "\(cut)")
        }
        try FileManager.default.createDirectory(at: disc, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: disc.appendingPathComponent("01.mp3"))
        XCTAssertFalse(StoreBackup.isEmptiedBook(package))
        for own in [book, disc] { try FileManager.default.removeItem(at: own) }
        XCTAssertFalse(StoreBackup.isEmptiedBook(package))
    }

    /// A folder of the package that can't be read says nothing of the files in it. They aren't taken for deleted: no
    /// version goes up without them, which would delete them on every device, and they don't count as gone where others
    /// are. A folder that never goes up holds nothing back.
    func testFilesInAFolderThatCannotBeReadAreNotTakenForDeleted() throws {
        let sandbox = try makeSandboxDirectory("store-backup-unreadable-folder")
        let files = FileManager.default, package = try makePackage(in: sandbox)
        let first = package.appendingPathComponent("audio/disc 1"), second = package.appendingPathComponent("audio/disc 2")
        for disc in [first, second] {
            try files.createDirectory(at: disc, withIntermediateDirectories: true)
            try Data(disc.lastPathComponent.utf8).write(to: disc.appendingPathComponent("01.mp3"))
        }
        let (backup, drive) = makeBackup(sandbox)
        _ = try backUp(package, with: backup)
        let copied = drive.copiedNames, pointer = try XCTUnwrap(StoreFetch.pointer(in: package))

        let caches = package.appendingPathComponent("cachedAudio")
        defer { for folder in [caches, second] { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) } }
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: caches.path)
        XCTAssertNoThrow(try backup.back(up: package, bookID: bookID))

        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: second.path)
        XCTAssertFalse(StoreBackup.looksChanged(package, since: pointer))
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID))
        XCTAssertEqual(drive.copiedNames, copied, "nothing went up")
        for gone in [first, package.appendingPathComponent("book.epub")] { try files.removeItem(at: gone) }
        let away = StoreFetch.pointer(in: package)?.files.filter { !$0.onThisDevice }.map(\.path)
        XCTAssertEqual(away, ["audio/disc 1/01.mp3", "book.epub"], "the second disc may be whole")
    }

    /// A file deleted after the backup looked at the package and before it copied that file: nothing goes up, nothing
    /// is left in staging, and the next backup takes the package as it is then.
    func testAFileDeletedAsTheBookIsCopiedIsLeftForTheNextBackup() throws {
        let sandbox = try makeSandboxDirectory("store-backup-deleted-at-the-copy")
        let package = try makePackage(in: sandbox)
        // Its name puts it after the book's file, which is in staging by the time this one is missed.
        let transcript = package.appendingPathComponent(TextMouthPaths.transcriptFileName)
        try Data("{}".utf8).write(to: transcript)
        let (backup, drive) = makeBackup(sandbox)
        drive.atNextListing(of: backup.folder.bookFolder(bookID).lastPathComponent) {
            try? FileManager.default.removeItem(at: transcript)
        }
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) { XCTAssertTrue($0 is StoreBackup.FilesAreAway, "\($0)") }
        XCTAssertTrue(drive.copiedNames.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: backup.staging.path), [])
        let next = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(next.manifest.files.map(\.path), ["book.epub", "bookInfo.json", "content.md"])
    }

    // MARK: - A replaced book (B142)

    /// Backs up a book whose file holds `old`, and puts a new package whose file holds `new` in its place with its
    /// pointer, as Replace Existing does. The new file has the old one's name, size and date. A `recovered` file is
    /// one that another device's version left out, which the pointer marks for the next backup to put back (B141).
    private func replace(
        _ old: String, with new: String, recovered: Bool = false, in sandbox: URL, backup: StoreBackup
    ) throws -> (sent: StoreBackupResult, package: URL) {
        /// A package in the folder `name`, whose book file holds `content` and has the date the two files share.
        func package(_ name: String, content: String) throws -> URL {
            let package = try makePackage(in: sandbox.appendingPathComponent(name, isDirectory: true), content: content)
            let date = Date(timeIntervalSince1970: 1_800_000_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: package.appendingPathComponent("book.epub").path)
            return package
        }
        let first = try package("Old", content: old), second = try package("New", content: new)
        let sent = try backUp(first, with: backup)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: first))
        let index = try XCTUnwrap(pointer.files.firstIndex { $0.path == "book.epub" })
        XCTAssertTrue(StoreBackup.isAsRecorded(second.appendingPathComponent("book.epub"), by: pointer.files[index]), "the two files differ in more than their bytes")
        if recovered { pointer.files[index].cacheNamedSource = false }
        try handOn(pointer, to: second)
        return (sent, second)
    }

    /// A book's new file with the old one's name, size and date passed for the old one, and never went up. The first
    /// look after a replacement finds the book changed, whatever its files' dates, and its backup reads them.
    func testAReplacedFileOfTheSameNameSizeAndDateGoesUp() throws {
        for recovered in [false, true] {
            let sandbox = try makeSandboxDirectory("store-backup-replaced")
            let (backup, _) = makeBackup(sandbox)
            let (sent, package) = try replace("Chapter four.", with: "Chapter five.", recovered: recovered, in: sandbox, backup: backup)
            XCTAssertEqual(look(at: package, after: sent, with: backup), .changed)
            let next = try backUp(package, with: backup)
            let digest = try FileDigest.sha256(of: package.appendingPathComponent("book.epub"))
            XCTAssertEqual(next.manifest.files.first { $0.path == "book.epub" }?.sha256, digest, recovered ? "a recovered file" : "an ordinary one")
            XCTAssertEqual(look(at: package, after: next, with: backup), .unchanged)
        }
    }

    /// A book replaced by the very same file is read once: nothing goes up, and the next look tells the file by its
    /// size and date again.
    func testABookReplacedByTheSameFileIsReadOnceAndNotUploaded() throws {
        let sandbox = try makeSandboxDirectory("store-backup-replaced-same")
        let (backup, drive) = makeBackup(sandbox)
        let (sent, package) = try replace("Chapter four.", with: "Chapter four.", in: sandbox, backup: backup)
        let copied = drive.copiedNames
        XCTAssertEqual(try backup.back(up: package, bookID: bookID).manifestName, sent.manifestName)
        XCTAssertEqual(drive.copiedNames, copied)
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
    }

    /// A version that was recorded while its book got another package is handed on to a replacement alone. A book whose
    /// files are in the cloud, and one that is only a placeholder, have no times in their pointers either: with that
    /// version, all their files would count as deleted here, and go from the other devices too (B173).
    func testARecordedVersionIsHandedOnOnlyToAReplacement() throws {
        let sandbox = try makeSandboxDirectory("store-backup-handed-on")
        let (backup, _) = makeBackup(sandbox)
        func folder(_ name: String) -> URL { sandbox.appendingPathComponent(name, isDirectory: true) }
        let old = try makePackage(in: folder("Old")), first = try backUp(old, with: backup)
        var pointer = try XCTUnwrap(StoreFetch.pointer(in: old))
        let replacement = try makePackage(in: folder("New"), content: "Chapter five.")
        try handOn(pointer, to: replacement)
        try Data("Chapter one, edited.".utf8).write(to: old.appendingPathComponent("book.epub"))
        let newer = try backUp(old, with: backup)
        XCTAssertNotEqual(newer.manifestName, first.manifestName)

        for (name, files) in [("In the cloud", pointer.files), ("A placeholder", [])] {
            let package = folder(name)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            pointer.files = files.map { file in
                var away = file
                (away.onThisDevice, away.modified) = (false, 0)
                return away
            }
            try StoreFetch.write(pointer, in: package)
            try backup.handOn(newer, bookID: bookID, to: package)
            XCTAssertEqual(StoreFetch.storedPointer(in: package), pointer, name)
        }
        // A package that only moved names the version it holds, and its files' times.
        let moved = StoreFetch.storedPointer(in: old)
        try backup.handOn(first, bookID: bookID, to: old)
        XCTAssertEqual(StoreFetch.storedPointer(in: old), moved)

        try backup.handOn(newer, bookID: bookID, to: replacement)
        XCTAssertEqual(StoreFetch.storedPointer(in: replacement)?.manifest, newer.manifestName)
        XCTAssertEqual(look(at: replacement, after: newer, with: backup), .changed, "its own files still have to go up")
    }

    /// A bookInfo.json change alone makes no new manifest.
    func testARecordChangeAloneNeedsNoNewManifest() throws {
        let files = [
            StoreManifest.File(path: "book.epub", sha256: "a", blob: "a.epub", role: "content", size: 1),
            StoreManifest.File(path: "bookInfo.json", sha256: "b", blob: "b.json", role: "record", size: 1),
        ]
        let manifest = StoreManifest(formatVersion: 1, bookID: bookID, files: files)
        var changed = files
        changed[1].sha256 = "c"
        XCTAssertFalse(StoreBackup.needsNewManifest(existing: manifest, files: changed))
        changed[0].sha256 = "d"
        XCTAssertTrue(StoreBackup.needsNewManifest(existing: manifest, files: changed))
        XCTAssertTrue(StoreBackup.needsNewManifest(existing: nil, files: files))
    }

    /// A package holding a symbolic link isn't backed up, and nothing is copied.
    func testASymbolicLinkRefusesTheBook() throws {
        let sandbox = try makeSandboxDirectory("store-backup-link")
        let package = try makePackage(in: sandbox)
        try FileManager.default.createSymbolicLink(at: package.appendingPathComponent("link.epub"), withDestinationURL: package.appendingPathComponent("book.epub"))
        let (backup, drive) = makeBackup(sandbox)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID)) {
            XCTAssertEqual($0 as? SyncProblem, .damaged(file: "link.epub"))
        }
        XCTAssertTrue(drive.copiedNames.isEmpty)
    }

    /// A book that doesn't fit the budget is refused before anything is copied.
    func testBudgetRefusesBeforeCopying() throws {
        let sandbox = try makeSandboxDirectory("store-backup-budget")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID, budget: 5)) {
            XCTAssertEqual($0 as? StoreBackup.BudgetError, .overBudget)
        }
        XCTAssertTrue(drive.copiedNames.isEmpty)
    }

    /// The budget is 2 GB, or the free space less 1 GB when that is less.
    func testBudgetLimit() {
        XCTAssertEqual(StoreBackupBudget.limit(freeSpace: 100_000_000_000), 2_000_000_000)
        XCTAssertEqual(StoreBackupBudget.limit(freeSpace: 2_500_000_000), 1_500_000_000)
        XCTAssertEqual(StoreBackupBudget.limit(freeSpace: 500_000_000), 0)
    }

    /// Text books go first, then smaller first, the same way every run.
    func testOrder() {
        let a = StoreBackupCandidate(bookID: UUID(), isText: false, bytes: 10)
        let b = StoreBackupCandidate(bookID: UUID(), isText: true, bytes: 500)
        let c = StoreBackupCandidate(bookID: UUID(), isText: true, bytes: 5)
        XCTAssertEqual(StoreBackup.order([a, b, c]), [c, b, a])
    }

    /// A copy interrupted halfway, then run afresh, leaves no partial blob and nothing doubled.
    func testInterruptedBackupResumes() throws {
        let sandbox = try makeSandboxDirectory("store-backup-interrupt")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        drive.failCopies(after: 1)
        XCTAssertThrowsError(try backup.back(up: package, bookID: bookID))
        drive.failCopies(after: nil)
        let result = try backup.back(up: package, bookID: bookID)
        let stored = try names(drive, backup.folder.bookFolder(bookID))
        XCTAssertEqual(stored.count, 4)
        XCTAssertEqual(Set(drive.copiedNames).count, drive.copiedNames.count, "no blob went twice")
        XCTAssertTrue(stored.contains(result.manifestName))
    }

    /// A book locked in the Finder is backed up as any other, through the Mac's real access to the folder (B205). Its copies
    /// were locked too: none could get its name in the sync folder, and each launch left one more there and in `Staging/`.
    func testALockedBookIsBackedUpAndLeavesNoCopy() throws {
        let sandbox = try makeSandboxDirectory("store-backup-locked-file")
        let package = try makePackage(in: sandbox)
        let backup = makeRealBackup(sandbox)
        let file = package.appendingPathComponent("book.epub"), bookFolder = backup.folder.bookFolder(bookID)
        try lock(file, in: sandbox)

        let result = try backup.back(up: package, bookID: bookID)

        XCTAssertEqual(result.manifest.files.map(\.path), ["book.epub", "bookInfo.json", "content.md"])
        XCTAssertEqual(try everyName(in: backup.staging), [])
        XCTAssertEqual(try everyName(in: bookFolder), result.uploadNames.sorted())
        XCTAssertFalse(result.uploadNames.contains { SavedFile.isLocked(bookFolder.appendingPathComponent($0)) })
        XCTAssertTrue(SavedFile.isLocked(file), "the listener's own file stays locked")
    }

    /// The copies of a book whose file is read-only, as one from a CD was, aren't read-only in the sync folder (B340). That
    /// the file becomes writable is no change to the book, so nothing is sent again.
    func testAReadOnlyBookIsSentOnceAndItsCopiesAreWritable() throws {
        let sandbox = try makeSandboxDirectory("store-backup-read-only")
        let package = try makePackage(in: sandbox), file = package.appendingPathComponent("book.epub")
        let (backup, _) = makeBackup(sandbox), bookFolder = backup.folder.bookFolder(bookID)
        XCTAssertEqual(chmod(file.path, 0o444), 0)

        let sent = try backup.back(up: package, bookID: bookID)
        try backup.markUploaded(package: package, bookID: bookID, result: sent)

        let copies = sent.uploadNames.map { bookFolder.appendingPathComponent($0).path }
        XCTAssertEqual(copies.count, 4)
        XCTAssertEqual(copies.filter { !FileManager.default.isWritableFile(atPath: $0) }, [])
        XCTAssertEqual(chmod(file.path, 0o644), 0)
        XCTAssertEqual(look(at: package, after: sent, with: backup), .unchanged)
    }

    /// The locked copies that an older TextMouth left of a book, in `Staging/` and in the book's folder, go once the book is
    /// backed up (B205). One with other bytes stays, and so do a copy that another device is making and a blob that is locked.
    func testLockedCopiesOfAnOlderVersionGoOnceTheBookIsBackedUp() throws {
        let sandbox = try makeSandboxDirectory("store-backup-locked-copies")
        let package = try makePackage(in: sandbox)
        let backup = makeRealBackup(sandbox), bookFolder = backup.folder.bookFolder(bookID)
        let file = package.appendingPathComponent("book.epub")
        try lock(file, in: sandbox)
        for folder in [backup.staging, bookFolder] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // Two launches.
        for _ in 0..<2 {
            try FileManager.default.copyItem(at: file, to: backup.staging.appendingPathComponent(UUID().uuidString.lowercased()))
            try FileManager.default.copyItem(at: file, to: bookFolder.appendingPathComponent(".partial-" + UUID().uuidString.lowercased()))
        }
        let other = backup.staging.appendingPathComponent(UUID().uuidString.lowercased())
        try Data("Chapter two.".utf8).write(to: other)
        try lock(other, in: sandbox)
        let making = bookFolder.appendingPathComponent(".partial-" + UUID().uuidString.lowercased())
        try FileManager.default.copyItem(at: file, to: making)
        SavedFile.unlock(making)

        let first = try backup.back(up: package, bookID: bookID)
        XCTAssertEqual(try everyName(in: backup.staging), [other.lastPathComponent])
        XCTAssertEqual(try everyName(in: bookFolder), (first.uploadNames + [making.lastPathComponent]).sorted())

        for name in first.uploadNames { try lock(bookFolder.appendingPathComponent(name), in: sandbox) }
        try Data("cover".utf8).write(to: package.appendingPathComponent("cover.jpg"))
        let second = try backup.back(up: package, bookID: bookID)
        XCTAssertNotEqual(second.manifestName, first.manifestName)
        XCTAssertTrue(Set(try everyName(in: bookFolder)).isSuperset(of: first.uploadNames + second.uploadNames))
    }

    /// A backup clears the book's folder of what a crash left half-made there, once that is an hour old (FU87).
    func testABackupSweepsTheBooksFolder() throws {
        let sandbox = try makeSandboxDirectory("store-backup-sweep")
        let (backup, drive) = makeBackup(sandbox)
        _ = try backup.back(up: makePackage(in: sandbox), bookID: bookID)
        XCTAssertEqual(drive.sweptFolders, [SyncNames.id(bookID): 3_600])
    }

    /// Uploaded once the drive says so, uploading while any file is, failed with its reason; evicted after.
    func testUploadStatesAndEviction() throws {
        let sandbox = try makeSandboxDirectory("store-backup-upload")
        let package = try makePackage(in: sandbox)
        let (backup, drive) = makeBackup(sandbox)
        let result = try backup.back(up: package, bookID: bookID)
        drive.setUpload(.uploading)
        XCTAssertEqual(backup.uploadState(of: result, bookID: bookID), .uploading)
        drive.setUpload(.uploaded)
        drive.setUpload(.failed(.outOfSpace), forName: result.manifestName)
        XCTAssertEqual(backup.uploadState(of: result, bookID: bookID), .failed(.outOfSpace))
        drive.setUpload(.notReported, forName: result.manifestName)
        XCTAssertEqual(backup.uploadState(of: result, bookID: bookID), .uploaded)
        drive.setUpload(.notReported)
        XCTAssertEqual(backup.uploadState(of: result, bookID: bookID), .notReported)

        try backup.markUploaded(package: package, bookID: bookID, result: result)
        let pointer = try SyncValueCoding.makeDecoder().decode(StorePointer.self, from: Data(contentsOf: package.appendingPathComponent(StorePointer.fileName)))
        XCTAssertEqual(pointer.uploaded, result.manifestName)
        XCTAssertEqual(backup.evictBlobs(of: result, bookID: bookID), result.uploadNames.count)
    }
}
