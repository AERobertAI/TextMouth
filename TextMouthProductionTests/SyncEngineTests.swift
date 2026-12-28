import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The engine over the stand-in drive (FR43, sections 4 and 6): a device's
/// identity, what it keeps in its outbox, what an exchange copies, and what
/// two devices tell each other. The cases that need the merge itself
/// (`SyncRegisters.merge`) are marked, and pass once sync-core's branch is in.
final class SyncEngineTests: XCTestCase {
    /// A made-up book.
    private let book = UUID(uuidString: "66666666-6666-6666-6666-666666666666") ?? UUID()

    /// The identity of a device on install `install`.
    private func identity(_ name: String = "Mac", install: String = "install-1") -> SyncDeviceIdentity {
        SyncDeviceIdentity(name: name, platform: "macos", appVersion: "0.6.0", installID: install)
    }

    /// A device's own folder, in a sandbox.
    private func local(_ sandbox: URL, _ name: String) -> SyncLocalFiles {
        SyncLocalFiles(root: sandbox.appendingPathComponent(name, isDirectory: true))
    }

    /// A shared drive and a folder over it.
    private func makeDrive(_ sandbox: URL) -> (drive: SyncTestDrive, folder: SyncFolder) {
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        return (drive, SyncFolder(root: drive.root, access: drive))
    }

    // MARK: - A readable index put back from a backup (B120)

    /// Make this test's private library the one that joined the store. No drive, network or running sync is needed.
    @MainActor
    private func joinedLibrary() throws -> SyncLocalFiles {
        let root = try makeCurrentDataDirectory("Restored Index")
        let preferences = TextMouthRuntime.current.preferences
        preservePreferences(SyncPreferences.keys)
        let store = UUID()
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        SyncPreferences.storeID.write(store, to: preferences)
        SyncPreferences.installID.write(identity().installID, to: preferences)
        return SyncLocalFiles(dataDirectory: root, storeID: store)
    }

    /// Before B120 the first recording sent the old title, speed, folder and list as fresh edits.
    /// They must be right before that recording, even when there is no connection to the other device.
    @MainActor
    func testPuttingBackOnlyAnOlderIndexTakesTheLastRecordOffline() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let shelf = BookFolder(name: "Before")
        var first = SyncTestFixtures.book(title: "First")
        first.manualSortOrder = 3
        let second = SyncTestFixtures.book(title: "Second")
        var library = Library(books: [first, second], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [first.id, second.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        let index = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: index)
        try await engine.record(library: library)

        library.edit(first.id) {
            $0.title = "Revised"
            $0.markEditedByHand([.title])
            $0.localWPM = 241
            $0.manualSortOrder = 8
        }
        try library.renameFolderThrowing(id: shelf.id, to: "After")
        library.readingList = ReadingList(bookIDs: [second.id, first.id], continuation: .stop, removesFinished: true)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)

        try backup.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let row = try XCTUnwrap(model.library.books.first { $0.id == first.id })
        XCTAssertEqual(row.title, "Revised")
        XCTAssertEqual(row.localWPM, 241)
        XCTAssertEqual(row.manualSortOrder, 3, "Manual order belongs to the copy")
        XCTAssertEqual(model.library.folders.first?.name, "After")
        XCTAssertEqual(model.library.readingList, library.readingList)
        XCTAssertEqual(files.savedIndexNumber, 3, "The repaired file is already on disk before any sync")
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.books.first?.title, "Revised")
        XCTAssertEqual(files.savedIndexNumber, 3, "A second launch did not repair it twice")
        let reopened = try SyncEngine(local: files, identity: identity())
        let result = try await reopened.record(library: again.library, removalIDs: [])
        XCTAssertEqual(result.recorded, 0, "Nothing from the backup may travel")
    }

    /// A surviving package for a book either absent from the copy or removed since.
    /// The test's current data directory owns the files and its teardown.
    private func packagedBook(
        _ name: String, feedID: UUID? = nil, checksum: String? = nil, packageName: String? = nil, id: UUID = UUID()
    ) throws -> Book {
        var row = SyncTestFixtures.book(id: id, title: name, format: .txt, md5: checksum)
        row.tmbDirectoryName = packageName ?? row.id.uuidString + ".tmb"
        if let feedID { row.feedLink = FeedBookLink(feedID: feedID, itemID: row.id.uuidString) }
        let package = row.tmbDirectory
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let content = package.appendingPathComponent("book.txt")
        try Data(name.utf8).write(to: content)
        row.filePath = content.path
        try row.saveBookInfoThrowing()
        return row
    }

    /// The copy's row of a book removed since goes, even across another launch. A book in neither recording stays. A
    /// newer package gets the titles and order from the recording, even if its bookInfo predates that change.
    /// A removed book whose package was put back from the Trash is a book again, at any launch and on every device.
    @MainActor
    func testOlderIndexDropsRemovedBooksUntilTheirPackagesAreBack() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let gone = try packagedBook("Removed")
        let trash = TextMouthPaths.root.appendingPathComponent("Trash.tmb", isDirectory: true)
        let local = SyncTestFixtures.book(title: "Only here")
        var original = Library(books: [gone, local])
        original.readingList = ReadingList(bookIDs: [gone.id, local.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(original))
        let index = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: index)
        try await engine.record(library: Library(books: [gone]))
        try FileManager.default.moveItem(at: gone.tmbDirectory, to: trash)
        var added = try packagedBook("Added")
        added.title = "Corrected"
        added.markEditedByHand([.title])
        var latest = Library(books: [added])
        latest.readingList = ReadingList(bookIDs: [added.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(latest))
        try await engine.record(library: latest)
        XCTAssertEqual(files.loadRegisters().entries[.book(gone.id, .presence)]?.value, .null)
        try backup.write(to: index, options: .atomic)

        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(Set(model.library.books.map(\.id)), [added.id, local.id])
        XCTAssertEqual(model.library.books.first { $0.id == added.id }?.title, added.title)
        XCTAssertEqual(model.library.readingList.bookIDs, [added.id, local.id])
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(Set(again.library.books.map(\.id)), [added.id, local.id])
        let reopened = try SyncEngine(local: files, identity: identity())
        try await reopened.record(library: again.library, removalIDs: [])
        let stillGone = await reopened.entry(for: .book(gone.id, .presence))
        XCTAssertEqual(stillGone?.value, .null)

        try FileManager.default.moveItem(at: trash, to: gone.tmbDirectory)
        for olderIndex in [false, true] {
            if olderIndex { try backup.write(to: index, options: .atomic) }
            let back = LibraryViewModel(initializeServices: false)
            back.loadLibraryIndex()
            LibraryPersistenceService.flushPendingSave()
            XCTAssertEqual(Set(back.library.books.map(\.id)), [added.id, local.id, gone.id], "older index: \(olderIndex)")
            XCTAssertEqual(back.library.readingList.bookIDs, [added.id, local.id])
            guard olderIndex else { continue }
            try await reopened.record(library: back.library, removalIDs: [])
            let presence = await reopened.entry(for: .book(gone.id, .presence))
            XCTAssertEqual(presence?.value, .bool(true))
        }
    }

    /// Keep Both gives identical files separate IDs. Only the extra ID that
    /// was actually recorded can bypass the check for an interrupted import.
    @MainActor
    func testOlderIndexRestoresAKeptDuplicateByID() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let first = try packagedBook("Two copies")
        let original = Library(books: [first])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(original))
        try await engine.record(library: original)
        let file = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: file)
        var kept = try packagedBook("Two copies", checksum: first.md5Hash)
        kept.localWPM = 228
        let latest = Library(books: [first, kept], readingList: ReadingList(bookIDs: [kept.id, first.id]))
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(latest))
        try await engine.record(library: latest)
        let interrupted = try packagedBook("Two copies", checksum: first.md5Hash)
        try backup.write(to: file, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.map(\.id), [first.id, kept.id])
        XCTAssertEqual(model.library.books.last?.localWPM, 228)
        XCTAssertEqual(model.library.readingList, latest.readingList)
        XCTAssertEqual(try Data(contentsOf: interrupted.bookFileURL), Data("Two copies".utf8))
        let again = try SyncEngine(local: files, identity: identity())
        let result = try await again.record(library: model.library, removalIDs: [])
        XCTAssertEqual(result.recorded, 0)
    }

    /// Both kinds of placeholder are already on disk. No package at all
    /// waits for the normal sync, including its Recently Deleted checks.
    @MainActor
    func testOlderIndexFindsUndownloadedBooksAndLeavesMissingPackagesToSync() async throws {
        let files = try joinedLibrary()
        let store = try XCTUnwrap(SyncPreferences.storeID.read(from: TextMouthRuntime.current.preferences))
        let engine = try SyncEngine(local: files, identity: identity())
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library()))
        try await engine.record(library: Library())
        let file = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: file)
        var row = SyncTestFixtures.book(title: "On another device")
        row.tmbDirectoryName = ""
        let content = SyncTestFixtures.content(of: row, manifest: "0123abcd.manifest.json")
        var away = try SyncPlaceholder.makePackage(for: SyncNewBook(book: row, content: content), storeID: store)
        var page = SyncTestFixtures.book(title: "A scheduled page", format: .html)
        page.tmbDirectoryName = ""
        page.webSource = WebSource(address: try XCTUnwrap(URL(string: "https://example.com/issue")))
        page.webSource?.reloadHours = 24
        page.webSource?.awaitsFirstLoad = true
        var web = try SyncPlaceholder.makeWebPackage(for: page)
        let absent = SyncTestFixtures.book(title: "Package no longer here")
        away.localWPM = 252
        web.localWPM = 190
        let list = ReadingList(bookIDs: [web.id, away.id, absent.id])
        let library = Library(books: [away, web, absent], readingList: list)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        try await engine.recordContent(content, for: away.id)
        try await engine.recordContent(SyncTestFixtures.content(of: absent), for: absent.id)
        try backup.write(to: file, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(Set(model.library.books.map(\.id)), [away.id, web.id])
        XCTAssertEqual(model.library.books.first { $0.id == away.id }?.localWPM, 252)
        XCTAssertEqual(model.library.books.first { $0.id == web.id }?.localWPM, 190)
        XCTAssertEqual(model.library.readingList.bookIDs, [web.id, away.id])
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: away.tmbDirectory, contentFile: away.bookFileURL))
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: web.tmbDirectory, contentFile: web.bookFileURL))
        let next = try SyncEngine(local: files, identity: identity())
        let recorded = try await next.record(library: model.library, removalIDs: [])
        XCTAssertEqual(recorded.recorded, 0)
        let apply = await next.application(for: model.library, voices: nil)
        XCTAssertEqual(apply.booksToAdd.map(\.book.id), [absent.id])
        XCTAssertEqual(apply.library.readingList, list)
    }

    /// A folder can leave an empty directory behind. It is not a new folder,
    /// even when dropping its old row left the whole library empty.
    @MainActor
    func testRemovedEmptyFolderIsNotAdoptedAgainAfterAnIndexRestore() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let shelf = BookFolder(name: "Former folder")
        let directory = TextMouthPaths.libraryDir.appendingPathComponent(shelf.name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = Library(folders: [shelf])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(original))
        try await engine.record(library: original)
        let index = TextMouthPaths.libraryIndexFile
        let copy = try Data(contentsOf: index)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library()))
        try await engine.record(library: Library())
        XCTAssertEqual(files.loadRegisters().entries[.folder(shelf.id, .presence)]?.value, .null)
        try copy.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertTrue(model.library.folders.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path))
        let again = try SyncEngine(local: files, identity: identity())
        let result = try await again.record(library: model.library, removalIDs: [])
        XCTAssertEqual(result.recorded, 0)
    }

    /// Neither Try Again nor a directory returning while the app runs can let the
    /// older rows through. A listener's edit after the repair survives a restart
    /// before sync has so much as looked at the repaired library.
    @MainActor
    func testTryAgainAndDirectoryReturnRestoreOnceAndKeepTheNextEdit() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let row = SyncTestFixtures.book()
        var library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        let index = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: index)
        library.edit(row.id) { $0.localWPM = 218 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        try Data("{".utf8).write(to: index, options: .atomic)
        defer { LibraryPersistenceService.resumeIndexWrites() }
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.indexRecovery)
        try backup.write(to: index, options: .atomic)
        XCTAssertEqual(model.retryLibraryIndex(), .restored(bookCount: 1))
        XCTAssertEqual(model.library.books.first?.localWPM, 218)
        XCTAssertEqual(files.savedIndexNumber, 3)

        try backup.write(to: index, options: .atomic)
        model.reloadLibraryAfterDataDirectoryReturned()
        XCTAssertEqual(model.library.books.first?.localWPM, 218)
        model.library.edit(row.id) { $0.localWPM = 246 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.books.first?.localWPM, 246)
        let reopened = try SyncEngine(local: files, identity: identity())
        let sent = try await reopened.record(library: again.library, removalIDs: [])
        XCTAssertEqual(sent.recorded, 1)
        XCTAssertEqual(files.loadBaseline().values[.book(row.id, .rate)], SyncValueCoding.number(246))
    }

    /// A checkpoint in the journal has no newer library.json yet. Even a recording with
    /// nothing to send dates that file once it is written. A detached engine dates none.
    @MainActor
    func testOnlyTheLocalRecordTakesTheCompletedIndexNumber() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let row = SyncTestFixtures.book()
        var library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        XCTAssertEqual(files.loadBaseline().indexNumber, 1)
        XCTAssertFalse(String(decoding: try SyncFormats.encode(files.loadRegisters()), as: UTF8.self).contains("indexNumber"))
        library.edit(row.id) { $0.readingPosition = ReadingPosition(chapterIndex: 1, characterOffset: 25) }
        LibraryPersistenceService.saveReadingCheckpoint(library, of: row.id)
        try await engine.record(library: library)
        XCTAssertEqual(files.loadBaseline().indexNumber, 1)
        XCTAssertTrue(LibraryPersistenceService.booksWithCheckpointsAhead().contains(row.id))
        LibraryPersistenceService.flushPendingSave()
        let noEdit = try await engine.record(library: library)
        XCTAssertEqual(noEdit.recorded, 0)
        XCTAssertEqual(files.loadBaseline().indexNumber, 2)

        let other = local(try makeSandboxDirectory("another-library"), "other")
        let detached = try SyncEngine(local: other, identity: identity())
        try await detached.record(library: library)
        XCTAssertNil(other.loadBaseline().indexNumber)
    }

    /// A change coming from another device dates this device's file once it lands.
    /// Between the two writes a restart has a newer index, never an older one.
    @MainActor
    func testAppliedValuesDateTheIndexThatLanded() async throws {
        let files = try joinedLibrary()
        let row = SyncTestFixtures.book()
        let library = Library(books: [row])
        let engine = try SyncEngine(local: files, identity: identity())
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        var registers = files.loadRegisters()
        let title = SyncTestFixtures.entry(.book(row.id, .title), .string("Elsewhere"), wall: 9_000_000_000_000, byHand: true)
        registers.merge([title])
        try files.saveRegisters(registers)
        let receiving = try SyncEngine(local: files, identity: identity())
        let application = await receiving.application(for: library, voices: nil)
        XCTAssertEqual(application.library.books.first?.title, "Elsewhere")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(application.library))
        XCTAssertEqual(files.loadBaseline().indexNumber, 1)
        let restarted = LibraryViewModel(initializeServices: false)
        restarted.loadLibraryIndex()
        XCTAssertEqual(restarted.library.books.first?.title, "Elsewhere")
        try await receiving.didApply(application, keys: application.appliedKeys)
        XCTAssertEqual(files.loadBaseline().indexNumber, 2)
        XCTAssertEqual(files.loadBaseline().values[title.key], title.value)
    }

    // MARK: - Which copies can be dated (B120)

    /// A package supplying a temporary row can itself be older than the recorded
    /// speed and marks. Moving in that book must not make the package win wholesale.
    @MainActor
    func testTryAgainCarriesOnlyActualReadingChangesFromAnOlderPackage() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let book = try packagedBook("Reading while waiting")
        var library = Library(books: [book])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        let file = TextMouthPaths.libraryIndexFile
        let copy = try Data(contentsOf: file)
        let recorded = Bookmark(number: 1, chapterIndex: 0, characterOffset: 24)
        library.edit(book.id) {
            $0.localWPM = 253
            $0.bookmarks = [recorded]
        }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)

        try Data("{".utf8).write(to: file, options: .atomic)
        defer { LibraryPersistenceService.resumeIndexWrites() }
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.indexRecovery)
        let added = Bookmark(number: 1, chapterIndex: 0, characterOffset: 97)
        model.library.edit(book.id) {
            $0.readingPosition = ReadingPosition(characterOffset: 103)
            $0.bookmarks = [added]
        }
        try copy.write(to: file, options: .atomic)
        XCTAssertEqual(model.retryLibraryIndex(), .restored(bookCount: 1))
        let merged = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(merged.localWPM, 253)
        XCTAssertEqual(merged.readingPosition?.characterOffset, 103)
        XCTAssertEqual(Set(merged.bookmarks.map(\.id)), [recorded.id, added.id])
    }

    /// A dated place from another device can still be later than a move during recovery.
    func testEarlierProvisionalMoveCannotReplaceALaterRecordedPlace() {
        let original = SyncTestFixtures.book()
        var session = original, restored = original
        session.readingPosition = ReadingPosition(characterOffset: 50)
        session.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 10)
        session.lastPlaybackStarted = Date(timeIntervalSince1970: 11)
        restored.readingPosition = ReadingPosition(characterOffset: 20)
        restored.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 12)
        let state = SyncProjection.readingEdits(from: original, to: session, over: restored)
        XCTAssertEqual(state.readingPosition, restored.readingPosition)
        XCTAssertEqual(state.lastPlaybackStarted, session.lastPlaybackStarted)
    }

    /// An actual local removal needs to reach the recorder. Another receipt
    /// written just before an interrupted move must never cost a book.
    @MainActor
    func testOlderRowCannotCancelAPendingRemovalOrFinishAnInterruptedOne() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 100) })
        let gone = try packagedBook("Moved"), stillHere = try packagedBook("Stayed")
        var library = Library(books: [gone, stillHere])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library, removalIDs: [])
        let index = TextMouthPaths.libraryIndexFile
        let copy = try Data(contentsOf: index)
        library.readingList = ReadingList(bookIDs: [gone.id, stillHere.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library, removalIDs: [])
        let moved = TextMouthPaths.root.appendingPathComponent("Aside.tmb", isDirectory: true)
        let now = Date(timeIntervalSince1970: 200)
        try files.removing(gone.id, at: now) {
            try FileManager.default.moveItem(at: gone.tmbDirectory, to: moved)
        }
        try files.removing(stillHere.id, at: now) {}
        try copy.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.map(\.id), [stillHere.id])
        XCTAssertEqual(model.library.readingList.bookIDs, [stillHere.id])
        let reopened = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 300) })
        try await reopened.record(library: model.library, removalIDs: files.removalIDs())
        let entries = files.loadRegisters().entries
        XCTAssertEqual(entries[.book(gone.id, .presence)]?.value, .null)
        XCTAssertEqual(entries[.book(stillHere.id, .presence)]?.value, .bool(true))
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent("book.txt")), Data("Moved".utf8))
        XCTAssertEqual(try Data(contentsOf: stillHere.bookFileURL), Data("Stayed".utf8))
    }

    /// A later import reused the name while the removal waited in this device's
    /// queue. An older row must never become the owner of that new package.
    @MainActor
    func testPendingRemovalCannotTakeOverAReusedPackageName() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 100) })
        let gone = try packagedBook("Earlier")
        var original = Library(books: [gone])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(original))
        try await engine.record(library: original, removalIDs: [])
        let file = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: file)
        original.readingList = ReadingList(bookIDs: [gone.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(original))
        try await engine.record(library: original, removalIDs: [])
        let aside = TextMouthPaths.root.appendingPathComponent("Aside.tmb", isDirectory: true)
        try files.removing(gone.id, at: Date(timeIntervalSince1970: 200)) {
            try FileManager.default.moveItem(at: gone.tmbDirectory, to: aside)
        }
        let replacement = try packagedBook("Imported here", packageName: gone.tmbDirectoryName)
        let info = TextMouthPaths.bookInfoPath(in: replacement.tmbDirectory)
        let before = try Data(contentsOf: info)
        try backup.write(to: file, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.map(\.id), [replacement.id])
        XCTAssertTrue(model.library.readingList.bookIDs.isEmpty)
        let next = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 300) })
        try await next.record(library: model.library, removalIDs: files.removalIDs())
        let recorded = files.loadRegisters().entries
        XCTAssertEqual(recorded[.book(gone.id, .presence)]?.value, .null)
        XCTAssertEqual(recorded[.book(replacement.id, .presence)]?.value, .bool(true))
        XCTAssertEqual(try Data(contentsOf: replacement.bookFileURL), Data("Imported here".utf8))
        XCTAssertEqual(try Data(contentsOf: info), before)
        XCTAssertEqual(try Data(contentsOf: aside.appendingPathComponent("book.txt")), Data("Earlier".utf8))
    }

    /// A folder move freed the old name for another import. Both files exist,
    /// so following the path from the backup would open the wrong book.
    @MainActor
    func testOlderIndexFollowsAMovedBookWhenItsOldNameIsInUse() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        var moved = try packagedBook("First book")
        let first = Library(books: [moved])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(first))
        try await engine.record(library: first)
        let index = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: index)

        let source = moved.tmbDirectory
        let folder = BookFolder(name: "Plays")
        moved.folderPath = folder.fullPath
        let destination = moved.tmbDirectory
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: destination)
        moved.nameFile(in: destination)
        try moved.saveBookInfoThrowing()
        let added = try packagedBook("Second book", packageName: moved.tmbDirectoryName)
        let latest = Library(books: [moved, added], folders: [folder])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(latest))
        try await engine.record(library: latest)
        try backup.write(to: index, options: .atomic)

        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        let original = try XCTUnwrap(model.library.books.first { $0.id == moved.id })
        let second = try XCTUnwrap(model.library.books.first { $0.id == added.id })
        XCTAssertEqual(original.fileLocation, moved.fileLocation)
        XCTAssertEqual(second.fileLocation, added.fileLocation)
        XCTAssertEqual(try Data(contentsOf: original.bookFileURL), Data("First book".utf8))
        XCTAssertEqual(try Data(contentsOf: second.bookFileURL), Data("Second book".utf8))
        let reopened = try SyncEngine(local: files, identity: identity())
        let changes = try await reopened.record(library: model.library, removalIDs: [])
        XCTAssertEqual(changes.recorded, 0)
    }

    /// Replace Existing kept the ID. Only the version in this store can take
    /// the place of a package now gone, even with another copy alongside it.
    @MainActor
    func testOlderIndexFindsTheRecordedReplacementUnderItsNewName() async throws {
        let files = try joinedLibrary()
        let store = try XCTUnwrap(SyncPreferences.storeID.read(from: TextMouthRuntime.current.preferences))
        let engine = try SyncEngine(local: files, identity: identity())
        var first = try packagedBook("First edition")
        first.manualSortOrder = 4
        let start = Library(books: [first])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(start))
        try await engine.record(library: start)
        let index = TextMouthPaths.libraryIndexFile
        let backup = try Data(contentsOf: index)

        let aside = TextMouthPaths.root.appendingPathComponent("Original.tmb", isDirectory: true)
        try FileManager.default.moveItem(at: first.tmbDirectory, to: aside)
        var next = try packagedBook("Second edition", checksum: "second", packageName: "New.tmb", id: first.id)
        next.manualSortOrder = 9
        next.localWPM = 237
        let current = Library(books: [next])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(current))
        try await engine.record(library: current)
        let version = SyncContent(manifest: "new.manifest.json", of: next)
        try await engine.recordContent(version, for: next.id)
        var pointer = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: store, bookID: next.id,
            manifest: version.manifest, uploaded: version.manifest, files: []
        )
        try StoreFetch.write(pointer, in: next.tmbDirectory)
        let other = try packagedBook("Another store", checksum: next.md5Hash, packageName: "Other.tmb", id: next.id)
        pointer.storeID = UUID()
        try StoreFetch.write(pointer, in: other.tmbDirectory)

        try backup.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.count, 1)
        let restored = try XCTUnwrap(model.library.books.first)
        XCTAssertEqual(restored.id, first.id)
        XCTAssertEqual(restored.fileLocation, next.fileLocation)
        XCTAssertEqual(restored.md5Hash, next.md5Hash)
        XCTAssertEqual(restored.localWPM, 237)
        XCTAssertEqual(restored.manualSortOrder, 4)
        XCTAssertEqual(try Data(contentsOf: restored.bookFileURL), Data("Second edition".utf8))
        XCTAssertEqual(try Data(contentsOf: other.bookFileURL), Data("Another store".utf8))
        XCTAssertEqual(try Data(contentsOf: aside.appendingPathComponent("book.txt")), Data("First edition".utf8))
        let reopened = try SyncEngine(local: files, identity: identity())
        let changes = try await reopened.record(library: model.library, removalIDs: [])
        XCTAssertEqual(changes.recorded, 0)

        // With two matching versions the walk cannot choose by name or order.
        pointer.storeID = store
        try StoreFetch.write(pointer, in: other.tmbDirectory)
        try backup.write(to: index, options: .atomic)
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.books.first?.fileLocation, first.fileLocation)
        XCTAssertEqual(try Data(contentsOf: next.bookFileURL), Data("Second edition".utf8))
        XCTAssertEqual(try Data(contentsOf: other.bookFileURL), Data("Another store".utf8))
    }

    /// The directory vanished before the repair could write. Even an otherwise
    /// empty recording after it comes back must not backdate the local record.
    @MainActor
    func testFailedRepairThenRecordingAndRestartCannotMakeAnOldCopyCurrent() async throws {
        let pair = try await twoRecordedIndexes()
        let root = TextMouthPaths.root
        let file = TextMouthPaths.libraryIndexFile
        try pair.copy.write(to: file, options: .atomic)
        let copy = try XCTUnwrap(LibraryPersistenceService.load().library)
        let record = try XCTUnwrap(SyncLocalFiles.indexRecord(
            in: root, preferences: TextMouthRuntime.current.preferences, newerThan: 1
        ))
        LibraryPersistenceService.continueIndexNumbers(after: try XCTUnwrap(record.baseline.indexNumber))
        let restored = record.restoring(copy)
        DataDirectoryGate.close(root)
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(restored))
        DataDirectoryGate.open(root)
        XCTAssertEqual(try Data(contentsOf: file), pair.copy)
        let engine = try SyncEngine(local: pair.files, identity: identity())
        try await engine.record(library: restored, removalIDs: [])
        XCTAssertEqual(pair.files.loadBaseline().indexNumber, 2)
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.books.first?.localWPM, 214)
        XCTAssertEqual(pair.files.savedIndexNumber, 3)
    }

    /// A feed's library folder has shared keys. The feed's own library.json
    /// holds only local item rows. Neither file can backdate the other.
    @MainActor
    func testTheFeedFolderReturnsButEpisodeProgressBelongsToItsOwnIndex() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let shelf = BookFolder(name: "First folder")
        let address = try XCTUnwrap(URL(string: "https://example.com/show.xml"))
        let show = Feed(feedURL: address, folderID: shelf.id, subscribedDate: Date(timeIntervalSince1970: 1_000))
        let episode = try packagedBook("Episode", feedID: show.id)
        let row = SyncTestFixtures.book()
        var library = Library(books: [row, episode], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [row.id, episode.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library, feeds: [show])
        let index = TextMouthPaths.libraryIndexFile
        let feedIndex = FeedPaths.indexFile(of: show.id, in: TextMouthPaths.root)
        let oldIndex = try Data(contentsOf: index)
        let oldItems = try Data(contentsOf: feedIndex)
        XCTAssertNil(Library.IndexNumber.taken(from: oldItems).number)

        library.edit(episode.id) { $0.readingPosition = ReadingPosition(characterOffset: 57) }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        XCTAssertEqual(try Data(contentsOf: index), oldIndex)
        try library.renameFolderThrowing(id: shelf.id, to: "New folder")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library, feeds: [show])
        let latestItems = try Data(contentsOf: feedIndex)
        XCTAssertNotEqual(latestItems, oldItems)
        try oldIndex.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.folders.first?.id, show.folderID)
        XCTAssertEqual(model.library.folders.first?.name, "New folder")
        XCTAssertEqual(model.library.readingList.bookIDs, [row.id, episode.id])
        XCTAssertEqual(model.library.books.first { $0.id == episode.id }?.readingPosition?.characterOffset, 57)
        XCTAssertEqual(try Data(contentsOf: feedIndex), latestItems)

        // Only the episode goes back. Its row has never been a change to send.
        try oldItems.write(to: feedIndex, options: .atomic)
        model.loadLibraryIndex()
        let restored = try XCTUnwrap(model.library.books.first { $0.id == episode.id })
        XCTAssertNil(restored.readingPosition)
        let reopened = try SyncEngine(local: files, identity: identity())
        let recorded = try await reopened.record(library: model.library, feeds: [show], removalIDs: [])
        XCTAssertEqual(recorded.recorded, 0)
        XCTAssertNil(files.loadBaseline().values[.book(episode.id, .position)])
    }

    /// Damage still takes B98's narrower path. A second failed read must not
    /// reset the numbering. The change made while recovering remains a new choice.
    @MainActor
    func testRebuildAfterRepeatedDamageKeepsTheRecoveredListAndTheNextEdit() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let first = try packagedBook("One"), second = try packagedBook("Two")
        var library = Library(books: [first, second])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        library.readingList = ReadingList(bookIDs: [second.id, first.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        try Data("{".utf8).write(to: TextMouthPaths.libraryIndexFile, options: .atomic)
        defer { LibraryPersistenceService.resumeIndexWrites() }
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.readingList, library.readingList)
        guard case .stillUnreadable = model.retryLibraryIndex() else { return XCTFail("Still damaged") }
        model.library.readingList = ReadingList(bookIDs: [first.id])
        guard case .rebuilt = model.rebuildLibraryIndex() else { return XCTFail("Rebuild failed") }
        XCTAssertEqual(files.savedIndexNumber, 3)
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.readingList.bookIDs, [first.id])
        let reopened = try SyncEngine(local: files, identity: identity())
        try await reopened.record(library: again.library, removalIDs: [])
        XCTAssertNil(files.loadBaseline().values[.readingList(book: second.id)])
    }

    /// The automatic rebuild for a missing file must also pass the last recorded
    /// number before a second launch. It still takes its rows from the packages.
    @MainActor
    func testMissingIndexUsesTheRebuildAndAdvancesPastItsRecord() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let row = try packagedBook("On disk")
        var library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        library.readingList = ReadingList(bookIDs: [row.id])
        library.edit(row.id) { $0.title = "Only in the index" }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        let index = TextMouthPaths.libraryIndexFile
        try FileManager.default.moveItem(at: index, to: index.appendingPathExtension("gone"))
        // A fresh process has no in-memory number to rescue the rebuild.
        let root = TextMouthPaths.root
        _ = try makeCurrentDataDirectory("Between launches")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library()))
        StorageBoundary.shared.publish(root: root)
        XCTAssertNil(files.savedIndexNumber)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(model.library.readingList, library.readingList)
        XCTAssertEqual(files.savedIndexNumber, 3, "The first write already includes the recovered arrangement")
        let again = LibraryViewModel(initializeServices: false)
        again.loadLibraryIndex()
        XCTAssertEqual(again.library.books.first?.title, row.title)
    }

    /// The same library saved and recorded twice, with a copy of the first index.
    @MainActor
    private func twoRecordedIndexes() async throws -> (files: SyncLocalFiles, book: Book, copy: Data) {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let row = SyncTestFixtures.book()
        var library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        let backup = try Data(contentsOf: TextMouthPaths.libraryIndexFile)
        library.edit(row.id) { $0.localWPM = 214 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        return (files, row, backup)
    }

    /// The library reader in 0.6.17 knew four keys and kept everything else for the
    /// next save. Exercise its unknown-key path, including an actual edit and write.
    private struct BeforeNumbering: Decodable {
        var library: Library

        /// Read all top-level fields other than the four as unknown, as that reader did.
        init(from decoder: Decoder) throws {
            library = try Library(from: decoder)
            library.unknownKeys = UnknownKeys(from: decoder, besides: ["books", "folders", "folderSortSettings", "readingList"])
        }
    }

    /// An older writer passes through the new number. The newer device must
    /// still send the edit, with no number in anything the older device reads.
    @MainActor
    func testEqualNumberFromAnOlderWriterStillSendsTheEdit() async throws {
        let pair = try await twoRecordedIndexes()
        let index = TextMouthPaths.libraryIndexFile
        var older = try StoredJSON.decoder(isoDates: true).decode(BeforeNumbering.self, from: Data(contentsOf: index))
        older.library.edit(pair.book.id) { $0.localWPM = 259 }
        let edited = try LibraryPersistenceService.encodedIndex(older.library)
        XCTAssertEqual(Library.IndexNumber.taken(from: edited).number, 2)
        try edited.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.first?.localWPM, 259)
        let engine = try SyncEngine(local: pair.files, identity: identity())
        let result = try await engine.record(library: model.library, removalIDs: [])
        XCTAssertEqual(result.recorded, 1)
        let rate = await engine.entry(for: .book(pair.book.id, .rate))
        XCTAssertEqual(rate?.value, SyncValueCoding.number(259))
        XCTAssertFalse(String(decoding: try SyncFormats.encode(pair.files.loadRegisters()), as: UTF8.self).contains("indexNumber"))
    }

    /// The 0.6.17 change and snapshot readers are still the readers here. Give
    /// the older peer an unnumbered record. Both edits must cross the drive,
    /// even though no shared file carries this device's number.
    @MainActor
    func testNumberedAndUnnumberedPeersExchangeEditsBothWays() async throws {
        let files = try joinedLibrary()
        let scratch = try makeSandboxDirectory("Two versions")
        let oldFiles = local(scratch, "Unnumbered")
        let (drive, folder) = makeDrive(scratch)
        let here = try SyncEngine(local: files, identity: SyncDeviceIdentity(
            name: "Mac", platform: "macos", appVersion: "0.6.18", installID: identity().installID
        ))
        let there = try SyncEngine(local: oldFiles, identity: SyncDeviceIdentity(
            name: "Phone", platform: "ios", appVersion: "0.6.17", installID: "another"
        ))
        let row = SyncTestFixtures.book()
        var current = Library(books: [row])
        let first = current
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(current))
        let file = TextMouthPaths.libraryIndexFile
        let copy = try Data(contentsOf: file)
        try await here.record(library: current)
        try await there.record(library: first)
        current.edit(row.id) { $0.localWPM = 230 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(current))
        try await here.record(library: current)
        _ = try await here.exchange(in: folder)
        _ = try await there.exchange(in: folder)
        let received = await there.application(for: first, voices: nil)
        XCTAssertEqual(received.library.books.first?.localWPM, 230)
        try await there.didApply(received, keys: received.appliedKeys)
        var answer = received.library
        answer.edit(row.id) {
            $0.title = "Changed on the phone"
            $0.markEditedByHand([.title])
        }
        try await there.record(library: answer)
        XCTAssertNil(oldFiles.loadBaseline().indexNumber)
        _ = try await there.exchange(in: folder)
        _ = try await here.exchange(in: folder)
        let landed = await here.application(for: current, voices: nil)
        XCTAssertEqual(landed.library.books.first?.title, "Changed on the phone")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(landed.library))
        try await here.didApply(landed, keys: landed.appliedKeys)
        XCTAssertEqual(files.loadBaseline().indexNumber, 3)
        let own = folder.deviceFolder(await here.deviceID)
        let names = try drive.list(own).map(\.name)
        XCTAssertTrue(names.contains { $0.hasSuffix(".snapshot.json") })
        XCTAssertTrue(names.contains { $0.hasSuffix(".changes.json") })
        for name in names {
            let bytes = try Data(contentsOf: own.appendingPathComponent(name))
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("indexNumber"), name)
        }

        try copy.write(to: file, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.first?.title, "Changed on the phone")
        XCTAssertEqual(model.library.books.first?.localWPM, 230)
    }

    /// An older local baseline has no number. Neither does an old enough index.
    /// Both stay editable. The first numbered write must not date the latter as a backup.
    @MainActor
    func testEitherMissingNumberKeepsTheReadableIndex() async throws {
        let pair = try await twoRecordedIndexes()
        let index = TextMouthPaths.libraryIndexFile
        let current = pair.files.loadBaseline()
        var before = current
        before.indexNumber = nil
        try pair.files.saveBaseline(before)
        try pair.copy.write(to: index, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [pair.book])
        XCTAssertEqual(pair.files.savedIndexNumber, 1)

        try pair.files.saveBaseline(current)
        let legacy = try LibraryPersistenceService.encodedIndex(Library(books: [pair.book]))
        try legacy.write(to: index, options: .atomic)
        model.loadLibraryIndex()
        XCTAssertNil(pair.files.savedIndexNumber)
        XCTAssertEqual(model.library.books, [pair.book])
        model.library.edit(pair.book.id) { $0.localWPM = 302 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        XCTAssertEqual(pair.files.savedIndexNumber, 3)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.first?.localWPM, 302)
    }

    /// A whole data directory put back together (Time Machine) contains a matching pair.
    /// The files in the other copy of the library have no say in this one.
    @MainActor
    func testAWholeDataDirectoryRestoredTogetherIsNotAnOlderIndex() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let row = SyncTestFixtures.book()
        var library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        let backup = try makeDataDirectoryMoveDestination("Whole Library")
        try FileManager.default.copyItem(at: TextMouthPaths.root, to: backup)
        library.edit(row.id) { $0.localWPM = 221 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        StorageBoundary.shared.publish(root: backup)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [row])
        XCTAssertEqual(LibraryPersistenceService.savedIndexNumber(in: backup), 1)
        XCTAssertNil(files.savedIndexNumber)
    }

    /// The active bookmark, selected store, installation and library must all agree.
    /// Rejoining the same store after an edit with sync off must not erase that edit.
    @MainActor
    func testOffThenOnAnotherStoreAndAnotherInstallation() async throws {
        let pair = try await twoRecordedIndexes()
        let preferences = TextMouthRuntime.current.preferences
        let original = try XCTUnwrap(SyncPreferences.storeID.read(from: preferences))
        try pair.copy.write(to: TextMouthPaths.libraryIndexFile, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        SyncPreferences.storeID.write(UUID(), to: preferences)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [pair.book])
        SyncPreferences.storeID.write(original, to: preferences)
        SyncPreferences.installID.write("another-install", to: preferences)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [pair.book])

        SyncPreferences.installID.write(identity().installID, to: preferences)
        SyncPreferences.bookmark.write(nil, to: preferences)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [pair.book])
        model.library.edit(pair.book.id) { $0.localWPM = 279 }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        XCTAssertEqual(pair.files.savedIndexNumber, 2)
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books.first?.localWPM, 279)
        let engine = try SyncEngine(local: pair.files, identity: identity())
        let recorded = try await engine.record(library: model.library, removalIDs: [])
        XCTAssertEqual(recorded.recorded, 1)
    }

    /// A second library using the same preferences lacks this store's record and
    /// is independent even when both indexes name the same books.
    @MainActor
    func testAnotherLibraryDoesNotTakeTheFirstLibrarysRecord() async throws {
        let pair = try await twoRecordedIndexes()
        let second = try makeCurrentDataDirectory("Independent Library")
        try pair.copy.write(to: TextMouthPaths.libraryIndexFile, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.books, [pair.book])
        XCTAssertEqual(LibraryPersistenceService.savedIndexNumber(in: second), 1)
        XCTAssertNil(pair.files.savedIndexNumber)
    }

    // MARK: - Backups and removals

    /// The upload waits across a removal, both before and after its mark arrives.
    func testLateBackupCannotOutrankRemoval() async throws {
        let files = local(try makeSandboxDirectory("late-backup"), "a")
        let engine = try SyncEngine(local: files, identity: identity())
        let row = SyncTestFixtures.book()
        let content = SyncTestFixtures.content(of: row)
        try await engine.record(library: SyncTestFixtures.library(books: [row]))
        let scan = await engine.beginBackup()
        let removed = SyncTestFixtures.entry(.book(row.id, .presence), .null, wall: scan.wall + 1)
        let sent = try await engine.recordContent(content, for: row.id, replacing: nil, scanned: scan)
        XCTAssertTrue(sent)
        let entry = await engine.entry(for: .book(row.id, .content))
        XCTAssertEqual(entry?.stamp, scan)
        XCTAssertEqual(entry?.bringsBack(from: removed), false)

        try await engine.record(library: Library())
        let replaced = try await engine.recordContent(content, for: row.id, replacing: content.manifest, scanned: scan)
        XCTAssertFalse(replaced)
        let other = SyncTestFixtures.book()
        try await engine.record(library: SyncTestFixtures.library(books: [other]))
        let first = await engine.beginBackup()
        try await engine.record(library: Library())
        let accepted = try await engine.recordContent(SyncTestFixtures.content(of: other), for: other.id, replacing: nil, scanned: first)
        XCTAssertFalse(accepted)
        let late = await engine.entry(for: .book(other.id, .content))
        XCTAssertNil(late)
    }

    // MARK: - Identity

    /// A new device makes its ID once, and a restart keeps it.
    func testADeviceKeepsItsIdentity() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-identity")
        let files = local(sandbox, "a")
        let first = try SyncEngine(local: files, identity: identity())
        let second = try SyncEngine(local: files, identity: identity())
        let firstID = await first.deviceID
        let secondID = await second.deviceID
        XCTAssertEqual(firstID, secondID)
        XCTAssertEqual(firstID, firstID.lowercased())
        XCTAssertEqual(files.loadDevice()?.installID, "install-1")
    }

    /// A library restored onto another install takes a new device ID and starts an empty outbox.
    func testAnotherInstallTakesANewID() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-restore")
        let files = local(sandbox, "a")
        let original = try SyncEngine(local: files, identity: identity(install: "install-1"))
        try await original.recordKeep(true, for: [book])
        let restored = try SyncEngine(local: files, identity: identity(install: "install-2"))
        let originalID = await original.deviceID
        let restoredID = await restored.deviceID
        XCTAssertNotEqual(originalID, restoredID)
        let pending = await restored.pendingChanges()
        XCTAssertEqual(pending, 0, "the old device's outbox is not this device's")
    }

    // MARK: - The outbox

    /// A change is in the device's own outbox before any copy exists, and counted as waiting.
    func testAChangeIsInTheOutboxFirst() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-outbox")
        let files = local(sandbox, "a")
        let engine = try SyncEngine(local: files, identity: identity())
        try await engine.recordKeep(true, for: [book, UUID()])
        let pending = await engine.pendingChanges()
        XCTAssertEqual(pending, 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: files.outboxFolder.path)
        XCTAssertEqual(names, [SyncNames.changeFile(seq: 1, kind: .changes)])
    }

    /// An exchange publishes the device, copies the outbox in, and a fresh device also publishes a snapshot.
    func testExchangeCopiesTheOutboxAndPublishesTheDevice() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-exchange")
        let (drive, folder) = makeDrive(sandbox)
        drive.setUpload(.uploading)
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        try await engine.recordKeep(true, for: [book])
        let result = try await engine.exchange(in: folder)
        XCTAssertEqual(result.pendingChanges, 1, "uploading counts as waiting")
        let id = await engine.deviceID
        let names = try drive.list(folder.deviceFolder(id)).map(\.name)
        XCTAssertTrue(names.contains(SyncNames.deviceFile))
        XCTAssertTrue(names.contains(SyncNames.changeFile(seq: 1, kind: .changes)))
        XCTAssertTrue(names.contains(SyncNames.changeFile(seq: 2, kind: .snapshot)), "a new device publishes a snapshot")
        // The device file says who this is.
        let data = try Data(contentsOf: folder.deviceFolder(id).appendingPathComponent(SyncNames.deviceFile))
        XCTAssertEqual((try? SyncFormats.decodeDeviceFile(data))?.name, "Mac")
    }

    /// Once uploaded, nothing waits.
    func testNothingWaitsOnceUploaded() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-uploaded")
        let (_, folder) = makeDrive(sandbox)
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        try await engine.recordKeep(true, for: [book])
        let result = try await engine.exchange(in: folder)
        XCTAssertEqual(result.pendingChanges, 0)
    }

    /// A device that only sends (the iPhone going to the background) reads nothing.
    func testSendOnlyReadsNothing() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-sendonly")
        let (drive, folder) = makeDrive(sandbox)
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        _ = try await engine.exchange(in: folder, readsOthers: false)
        XCTAssertTrue(drive.readLimits.isEmpty)
    }

    /// An offline drive: the copy is local, and the problem is the network's when a read is wanted.
    func testOfflineKeepsTheChangesAndCopiesThem() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-offline")
        let (drive, folder) = makeDrive(sandbox)
        drive.setOffline(true)
        drive.setUpload(.uploading)
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        try await engine.recordKeep(true, for: [book])
        let result = try await engine.exchange(in: folder)
        XCTAssertEqual(result.pendingChanges, 1)
        XCTAssertEqual(drive.copiedNames.count, 2, "the change file and the snapshot")
    }

    /// Losing the baseline cannot turn a stale title into a new edit,
    /// even after a backup has written content into the empty file.
    /// The date on a newer place still counts (B109).
    func testLostBaselineDefersToKnownTitleAndKeepsNewerPlace() async throws {
        let files = local(try makeSandboxDirectory("lost-title"), "a")
        var row = SyncTestFixtures.book(title: "A")
        var place = ReadingPosition(characterOffset: 1)
        place.lastUpdated = Date(timeIntervalSince1970: 1_000)
        row.readingPosition = place
        let original = try SyncEngine(local: files, identity: identity())
        try await original.record(library: SyncTestFixtures.library(books: [row]))
        try files.saveBaseline(SyncProjection())
        let reopened = try SyncEngine(local: files, identity: identity())
        try await reopened.recordContent(SyncTestFixtures.content(of: row), for: row.id)
        row.title = "Z"
        place.characterOffset = 42
        place.lastUpdated = Date(timeIntervalSince1970: 2_000)
        row.readingPosition = place
        let library = SyncTestFixtures.library(books: [row])
        try await reopened.record(library: library)
        let again = try await reopened.record(library: library)
        XCTAssertEqual(again.recorded, 0)
        let applied = await reopened.application(for: library, voices: nil)
        XCTAssertEqual(applied.library.books.first?.title, "A")
        XCTAssertEqual(applied.library.books.first?.readingPosition, place)
        let entry = await reopened.entry(for: .book(row.id, .position))
        XCTAssertEqual(entry?.stamp.wall, 2_000_000)
    }

    /// A feed can finish loading after the first library record. A
    /// stale copy then must not revive a deleted subscription (B109).
    func testLostBaselineAlsoCoversFeedsLoadedLater() async throws {
        let files = local(try makeSandboxDirectory("lost-feed"), "a")
        let original = try SyncEngine(local: files, identity: identity())
        let address = try XCTUnwrap(URL(string: "https://example.com/program.xml"))
        let feed = Feed(feedURL: address, folderID: UUID(), subscribedDate: Date(timeIntervalSince1970: 1_000))
        try await original.record(library: Library(), feeds: [feed])
        try await original.record(library: Library(), feeds: [])
        try files.saveBaseline(SyncProjection())
        let reopened = try SyncEngine(local: files, identity: identity())
        try await reopened.record(library: Library())
        try await reopened.record(library: Library(), feeds: [feed])
        let applied = await reopened.application(for: Library(), feeds: [feed], voices: nil)
        XCTAssertEqual(applied.feeds.feedsToRemove, [feed.id])
    }

    /// With both index and baseline gone, invented folder IDs would
    /// duplicate a folder renamed elsewhere. Recover the original ID.
    func testRebuildWithDamagedBaselineUsesTheLocalRegisters() async throws {
        let root = try makeSandboxDirectory("lost-both")
        let store = UUID()
        let preferences = makeSandboxedPreferences("lost-both")
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        SyncPreferences.storeID.write(store, to: preferences)
        let files = SyncLocalFiles(dataDirectory: root, storeID: store)
        let engine = try SyncEngine(local: files, identity: identity())
        let shelf = BookFolder(name: "Talks")
        let row = SyncTestFixtures.book(folderPath: shelf.fullPath)
        var original = SyncTestFixtures.library(books: [row], folders: [shelf])
        original.readingList = ReadingList(bookIDs: [row.id], continuation: .stop)
        try await engine.record(library: original)
        try Data([0]).write(to: files.baselineURL)
        let saved = try XCTUnwrap(SyncLocalFiles.lastRecordedLibrary(in: root, preferences: preferences))
        let rebuilt = SyncTestFixtures.library(books: [row], folders: [BookFolder(name: shelf.name)])
        let restored = saved.restoringArrangement(of: rebuilt, readingList: true)
        XCTAssertEqual(restored.folders.map(\.id), [shelf.id])
        XCTAssertEqual(restored.readingList, original.readingList)
        XCTAssertFalse(files.loadBaseline().hasLibraryRecord)
    }

    /// A recovery from a package that missed the latest save must not
    /// send a cleared place, missing bookmark or old speed to the store,
    /// nor bring back a bookmark deleted since.
    func testRecoveryOfAnOlderRecordKeepsItsNewerReadingState() async throws {
        let files = local(try makeSandboxDirectory("older-record"), "a")
        let engine = try SyncEngine(local: files, identity: identity())
        var older = SyncTestFixtures.book()
        var newer = older
        var place = ReadingPosition(characterOffset: 89)
        place.lastUpdated = Date(timeIntervalSince1970: 9_000)
        newer.readingPosition = place
        newer.lastOpened = place.lastUpdated
        newer.localWPM = 275
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 12)
        let deleted = Bookmark(number: 1, chapterIndex: 0, characterOffset: 34)
        older.bookmarks = [deleted]
        try await engine.record(library: SyncTestFixtures.library(books: [older]))
        newer.bookmarks = [mark]
        try await engine.record(library: SyncTestFixtures.library(books: [newer]))
        let rebuilt = SyncTestFixtures.library(books: [older])
        let first = try await engine.record(library: rebuilt, readAgain: true)
        let second = try await engine.record(library: rebuilt)
        XCTAssertEqual([first.recorded, second.recorded], [0, 0])
        let applied = await engine.application(for: rebuilt, voices: nil)
        let restored = try XCTUnwrap(applied.library.books.first)
        XCTAssertEqual(restored.readingPosition, place)
        XCTAssertEqual(restored.lastOpened, newer.lastOpened)
        XCTAssertEqual(restored.bookmarks.map(\.id), [mark.id])
        XCTAssertEqual(restored.localWPM, 275)
    }

    // MARK: - Keys of a later TextMouth

    /// A device with a recorded library, to whose own files a later TextMouth then added keys before the listener went
    /// back to this version.
    private struct DeviceWithLaterKeys {
        let files: SyncLocalFiles
        let library: Library
        /// What the files held before those keys came.
        let registers: SyncRegisters, baseline: SyncProjection
        /// The items added, each with its file and the list it is in.
        let added: [(file: URL, list: String, items: [JSONValue])]
    }

    /// Such a device. The keys are of a kind never heard of here, and for a field of the book that was edited by hand.
    private func makeDeviceWithLaterKeys(_ name: String) async throws -> DeviceWithLaterKeys {
        let files = local(try makeSandboxDirectory(name), "a")
        let shelf = BookFolder(name: "Talks")
        var row = SyncTestFixtures.book(folderPath: shelf.fullPath)
        row.markEditedByHand([.author])
        var library = SyncTestFixtures.library(books: [row], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [row.id], continuation: .stop)
        let engine = try SyncEngine(local: files, identity: identity())
        try await engine.record(library: library)
        let registers = files.loadRegisters(), baseline = files.loadBaseline()

        let values: [(key: String, value: JSONValue)] = [
            ("laterKind/0a1b2c", .bool(true)),
            ("book/\(row.id.uuidString.lowercased())/laterField", .object(["pace": .number(1.5), "since": .unsigned(.max)])),
        ]
        let stamp = JSONValue.object(["wall": .integer(1), "counter": .integer(0), "device": .string("dev-b")])
        let added: [(file: URL, list: String, items: [JSONValue])] = [
            (files.registersURL, "entries", values.map {
                .object(["key": .string($0.key), "value": $0.value, "stamp": stamp, "byHand": .bool(true)])
            }),
            (files.baselineURL, "values", values.map { .object(["key": .string($0.key), "value": $0.value]) }),
            (files.baselineURL, "byHand", [.string(values[1].key)]),
        ]
        for (file, list, items) in added {
            guard case .object(var members) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file)),
                  case .array(let known)? = members[list] else {
                XCTFail("\(file.lastPathComponent) has no list \(list)")
                continue
            }
            // In front, as no order may matter to the reader.
            members[list] = .array(items + known)
            try SyncFormats.encode(JSONValue.object(members)).write(to: file)
        }
        return DeviceWithLaterKeys(files: files, library: library, registers: registers, baseline: baseline, added: added)
    }

    /// A later TextMouth's keys in this device's own files lose nothing else of those files. So the library is as it was
    /// recorded, and nothing of it is sent as a new change (B119).
    func testALaterTextMouthsKeysInOwnFilesSendNothing() async throws {
        let device = try await makeDeviceWithLaterKeys("later-keys")
        let registers = device.files.loadRegisters(), baseline = device.files.loadBaseline()
        XCTAssertEqual(registers.entries, device.registers.entries)
        XCTAssertEqual(registers.throughSeq, device.registers.throughSeq)
        XCTAssertEqual(baseline.values, device.baseline.values)
        XCTAssertEqual(baseline.byHand, device.baseline.byHand)

        let sent = device.files.loadDevice()?.lastSeq
        let reopened = try SyncEngine(local: device.files, identity: identity())
        let again = try await reopened.record(library: device.library)
        XCTAssertEqual(again.recorded, 0)
        XCTAssertEqual(device.files.loadDevice()?.lastSeq, sent, "no new file for the other devices")
        let applied = await reopened.application(for: device.library, voices: nil)
        XCTAssertEqual(applied.library, device.library)
    }

    /// Those keys stay in both files as they were through this version's own saves: after the next update, a baseline
    /// without them would take the library's old values for changes made just now. And what the listener changed before
    /// the first record is still a new change, which it would not be after a lost baseline (B119).
    func testALaterTextMouthsKeysStayInOwnFiles() async throws {
        let device = try await makeDeviceWithLaterKeys("later-keys-stay")
        let reopened = try SyncEngine(local: device.files, identity: identity())
        var library = device.library
        library.books[0].title = "Another Title"
        let edited = try await reopened.record(library: library)
        XCTAssertEqual(edited.recorded, 1)
        let key = SyncKey.book(library.books[0].id, .title)
        XCTAssertEqual(device.files.loadRegisters().entries[key]?.value, .string("Another Title"), "this version's own save")
        XCTAssertEqual(device.files.loadBaseline().values[key], .string("Another Title"))
        for (file, list, items) in device.added {
            let saved = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: file))[list]
            guard case .array(let all)? = saved else {
                XCTFail("\(file.lastPathComponent) has no list \(list)")
                continue
            }
            XCTAssertEqual(all.filter(items.contains), items, "\(list) in \(file.lastPathComponent)")
        }
    }

    /// The debug log says how many such keys a file holds and of which kinds, never an ID or a value. A key in two
    /// lists counts once.
    func testTheLogNamesTheKindsOfALaterTextMouthsKeys() async throws {
        let files = try await makeDeviceWithLaterKeys("later-keys-log").files
        XCTAssertEqual(
            SyncLocalFiles.line(aboutLaterItems: files.loadBaseline().laterItems, in: files.baselineURL),
            "SYNC_RUN: baseline.json holds keys of a later TextMouth, passed by and kept: 1 book/laterField, 1 laterKind"
        )
        XCTAssertNil(SyncLocalFiles.line(aboutLaterItems: [], in: files.baselineURL))
    }

    // MARK: - A book missing at launch (R7)

    /// A book missing at launch is not recorded as removed, however many times the library is recorded
    /// and even after the first apply (it is forgotten, not removed); a removal a person makes in the
    /// running app is recorded.
    func testAMissingBookIsNeverRemovedByTheLaunchButAPersonsRemovalIs() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-launch")
        let files = local(sandbox, "a")
        let kept = SyncTestFixtures.book()
        let engine = try SyncEngine(local: files, identity: identity())
        let recorded = try await engine.record(library: SyncTestFixtures.library(books: [kept])).recorded
        XCTAssertGreaterThan(recorded, 0)

        // The next launch: the book is missing, and stays so across several records.
        let relaunched = try SyncEngine(local: files, identity: identity())
        let empty = SyncTestFixtures.library()
        let first = try await relaunched.record(library: empty).recorded
        let second = try await relaunched.record(library: empty).recorded
        XCTAssertEqual([first, second], [0, 0])
        let presence = await relaunched.entry(for: .book(kept.id, .presence))
        XCTAssertEqual(presence?.value, .bool(true), "the book is still there in the registers")

        // The first apply could not put it back: it is forgotten, and no later record reports it removed.
        try await relaunched.settleLaunch(library: empty)
        let afterSettling = try await relaunched.record(library: empty).recorded
        XCTAssertEqual(afterSettling, 0)

        // A book a person removes in the running app is a removal.
        let other = SyncTestFixtures.book()
        let withOther = SyncTestFixtures.library(books: [other])
        let added = try await relaunched.record(library: withOther).recorded
        XCTAssertGreaterThan(added, 0)
        let removedCount = try await relaunched.record(library: empty).recorded
        XCTAssertEqual(removedCount, 1)
        let mark = await relaunched.entry(for: .book(other.id, .presence))
        XCTAssertEqual(mark?.value, .null)
    }

    // MARK: - Review items 2, 3, 4, 6, 15

    /// A library restored on the same install, whose folder already holds newer files of its device, takes a
    /// new identity and sends a snapshot, instead of finding its seqs "already there" and sending nothing.
    func testARestoredLibraryTakesANewIdentityAndIsHeard() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-restore-same-install")
        let (_, folder) = makeDrive(sandbox)
        let original = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let originalID = await original.deviceID
        for _ in 1...3 { try await original.recordKeep(true, for: [UUID()]) }
        _ = try await original.exchange(in: folder)

        // The library is restored from an older copy: it knows only the first file.
        let older = try makeSandboxDirectory("sync-engine-restore-copy")
        let restoredFiles = local(older, "a")
        try restoredFiles.prepare()
        try restoredFiles.saveDevice(SyncDeviceState(deviceID: originalID, incarnation: UUID(), installID: "install-1", lastSeq: 1))
        let restored = try SyncEngine(local: restoredFiles, identity: identity())
        let restoredBefore = await restored.deviceID
        XCTAssertEqual(restoredBefore, originalID)
        let result = try await restored.exchange(in: folder)
        XCTAssertTrue(result.tookNewIdentity)
        let restoredAfter = await restored.deviceID
        XCTAssertNotEqual(restoredAfter, originalID)
        let published = try FileManager.default.contentsOfDirectory(atPath: folder.deviceFolder(restoredAfter).path)
        XCTAssertTrue(published.contains(SyncNames.changeFile(seq: 1, kind: .snapshot)), "a snapshot under the new identity")
    }

    /// A held batch stays off this device through merges and a restart.
    /// A missing neighbour without a request still comes back. Recovering
    /// nearly all of the batch cannot confirm the remaining request.
    func testHeldBooksWaitForConfirmationAcrossLaunchAndApply() async throws {
        let files = local(try makeSandboxDirectory("sync-held-requests"), "a")
        let writer = try SyncEngine(local: files, identity: identity())
        let missing = SyncTestFixtures.book()
        let batch = (0...SyncEngine.massRemovalLimit).map { _ in SyncTestFixtures.book() }
        let last = try XCTUnwrap(batch.last)
        let full = SyncTestFixtures.library(books: batch + [missing])
        try await writer.record(library: full)
        for book in full.books {
            try await writer.recordContent(SyncTestFixtures.content(of: book), for: book.id)
        }
        for book in batch { try files.removing(book.id, at: Date()) {} }
        let engine = try SyncEngine(local: files, identity: identity())
        let empty = Library()
        let result = try await engine.record(library: empty, removalIDs: files.removalIDs())
        XCTAssertEqual(result.heldRemovals, batch.count)
        let merge = await engine.application(for: empty, voices: nil)
        XCTAssertEqual(merge.addedBookIDs, [missing.id])
        try await engine.didApply(merge, keys: merge.appliedKeys)
        let after = SyncTestFixtures.library(books: [missing])
        try await engine.settleLaunch(library: after)
        let still = try await engine.record(library: after, removalIDs: files.removalIDs())
        XCTAssertEqual(still.heldRemovals, batch.count)

        let reopened = try SyncEngine(local: files, identity: identity())
        var recovered = full
        recovered.removeBook(id: last.id)
        let waiting = try await reopened.record(library: recovered, removalIDs: files.removalIDs())
        XCTAssertEqual(waiting.heldRemovals, 1)
        let before = await reopened.entry(for: .book(last.id, .presence))
        XCTAssertEqual(before?.value, .bool(true))
        let next = await reopened.application(for: recovered, voices: nil)
        XCTAssertTrue(next.addedBookIDs.isEmpty)
        let sent = try await reopened.record(library: recovered, removalIDs: files.removalIDs(), confirming: waiting.heldKeys)
        XCTAssertEqual(sent.heldRemovals, 0)
        XCTAssertTrue(try files.removalIDs().isEmpty)
        let registers = files.loadRegisters()
        for book in full.books {
            XCTAssertEqual(registers.entries[.book(book.id, .presence)]?.value, book.id == last.id ? .null : .bool(true))
        }
    }

    /// A title edited just before the removal, whose record was under way as the book went, is stamped after the
    /// receipt. It must not count as a later word on the book: the removal follows it.
    func testARemovalFollowsAnEditStillBeingRecorded() async throws {
        let files = local(try makeSandboxDirectory("sync-removal-follows-edit"), "a")
        let gone = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        var library = SyncTestFixtures.library(books: [gone, kept])
        let first = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 100) })
        try await first.record(library: library, removalIDs: [])

        library.edit(gone.id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.title: "Corrected"])) }
        let before = try files.removalIDs()
        try files.removing(gone.id, at: Date(timeIntervalSince1970: 200)) {}
        let engine = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 300) })
        try await engine.record(library: library, removalIDs: before)
        library.removeBook(id: gone.id)
        try await engine.record(library: library, removalIDs: files.removalIDs())

        let presence = await engine.entry(for: .book(gone.id, .presence)), title = await engine.entry(for: .book(gone.id, .title))
        let mark = try XCTUnwrap(presence), edit = try XCTUnwrap(title)
        XCTAssertEqual(edit.value, .string("Corrected"))
        XCTAssertEqual(mark.value, .null)
        XCTAssertFalse(edit.bringsBack(from: mark))
        let merge = await engine.application(for: library, voices: nil)
        XCTAssertTrue(merge.addedBookIDs.isEmpty)
    }

    /// A receipt that a stop left behind, and an index lost at the next launch, must never remove a book that was
    /// recovered in between.
    func testALeftoverReceiptDoesNotOutrankARecovery() async throws {
        let files = local(try makeSandboxDirectory("sync-removal-leftover"), "a")
        let book = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        let full = SyncTestFixtures.library(books: [book, kept]), without = SyncTestFixtures.library(books: [kept])
        let first = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 100) })
        try await first.record(library: full, removalIDs: [])
        try files.removing(book.id, at: Date(timeIntervalSince1970: 200)) {}
        let receipt = files.root.appendingPathComponent("Removals/\(try XCTUnwrap(files.removalIDs().first).uuidString)")
        let leftover = try Data(contentsOf: receipt)
        let second = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 300) })
        try await second.record(library: without, removalIDs: files.removalIDs())
        try await second.record(library: full, removalIDs: files.removalIDs())
        let recovered = await second.entry(for: .book(book.id, .presence))
        XCTAssertEqual(recovered?.value, .bool(true))
        var edited = full
        edited.edit(book.id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.title: "Corrected"])) }
        try await second.record(library: edited, removalIDs: files.removalIDs())

        try leftover.write(to: receipt)
        let third = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 400) })
        try await third.record(library: without, removalIDs: files.removalIDs())
        let presence = await third.entry(for: .book(book.id, .presence))
        XCTAssertEqual(presence?.value, .bool(true))
    }

    /// While a batch waits for its answer, one book removed later is no part of it, and goes on every device as ever.
    func testOneRemovalIsSentWhileABatchIsHeld() async throws {
        let files = local(try makeSandboxDirectory("sync-removal-beside-held"), "a")
        let engine = try SyncEngine(local: files, identity: identity())
        let batch = (0...SyncEngine.massRemovalLimit).map { _ in SyncTestFixtures.book() }
        let one = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        var library = SyncTestFixtures.library(books: batch + [one, kept])
        try await engine.record(library: library, removalIDs: [])
        for book in batch {
            try files.removing(book.id, at: Date()) {}
            library.removeBook(id: book.id)
        }
        let held = try await engine.record(library: library, removalIDs: files.removalIDs())
        XCTAssertEqual(held.heldRemovals, batch.count)

        try files.removing(one.id, at: Date()) {}
        library.removeBook(id: one.id)
        let next = try await engine.record(library: library, removalIDs: files.removalIDs())
        XCTAssertEqual(next.heldRemovals, batch.count)
        let registers = files.loadRegisters()
        XCTAssertEqual(registers.entries[.book(one.id, .presence)]?.value, .null)
        for book in batch + [kept] {
            XCTAssertEqual(registers.entries[.book(book.id, .presence)]?.value, .bool(true))
        }
    }

    /// A held removal is dated by the Sync Now that sends it. A book read on another device while the batch waited is
    /// removed with the rest.
    func testAHeldRemovalIsDatedWhenItIsConfirmed() async throws {
        let files = local(try makeSandboxDirectory("sync-held-confirmed-later"), "a")
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        let first = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 100) })
        try await first.record(library: SyncTestFixtures.library(books: books), removalIDs: [])
        for book in books { try files.removing(book.id, at: Date(timeIntervalSince1970: 200)) {} }

        let engine = try SyncEngine(local: files, identity: identity(), now: { Date(timeIntervalSince1970: 400) })
        let held = try await engine.record(library: Library(), removalIDs: files.removalIDs())
        XCTAssertEqual(held.heldRemovals, books.count)
        try await engine.record(library: Library(), removalIDs: files.removalIDs(), confirming: held.heldKeys)

        let meanwhile = SyncTestFixtures.entry(.book(books[0].id, .title), .string("Corrected"), wall: 300_000, device: "b")
        let presence = await engine.entry(for: .book(books[0].id, .presence))
        let mark = try XCTUnwrap(presence)
        XCTAssertEqual(mark.value, .null)
        XCTAssertFalse(meanwhile.bringsBack(from: mark))
    }

    /// A full disk refuses the receipt, and is when a person deletes books. The removal goes ahead, and is noted once
    /// the package has made room.
    func testAFullDiskDoesNotRefuseARemoval() async throws {
        let files = local(try makeSandboxDirectory("sync-removal-full-disk"), "a")
        let engine = try SyncEngine(local: files, identity: identity())
        let gone = SyncTestFixtures.book(), kept = SyncTestFixtures.book()
        try await engine.record(library: SyncTestFixtures.library(books: [gone, kept]), removalIDs: [])
        var isFull = true
        try files.removing(gone.id, at: Date(), write: { data, file in
            if isFull { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: file, options: .atomic)
        }, perform: { isFull = false })
        try await engine.record(library: SyncTestFixtures.library(books: [kept]), removalIDs: files.removalIDs())
        let mark = await engine.entry(for: .book(gone.id, .presence))
        XCTAssertEqual(mark?.value, .null)
    }

    /// A mass removal, as index recovery makes, is held back and reported, not sent.
    func testAMassRemovalIsHeldBack() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-mass")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        let full = SyncTestFixtures.library(books: books)
        let initial = try await engine.record(library: full)
        XCTAssertGreaterThan(initial.recorded, 0)
        try await engine.settleLaunch(library: full)
        // The library empties at once, after the launch hold has settled.
        let emptied = try await engine.record(library: SyncTestFixtures.library())
        XCTAssertEqual(emptied.recorded, 0)
        XCTAssertEqual(emptied.heldRemovals, 6)
        let still = await engine.entry(for: .book(books[0].id, .presence))
        XCTAssertEqual(still?.value, .bool(true), "nothing was sent")
        // One or two removals are a person's.
        let two = SyncTestFixtures.library(books: Array(books.dropFirst(2)))
        let removed = try await engine.record(library: two)
        XCTAssertEqual(removed.recorded, 2)
        XCTAssertEqual(removed.heldRemovals, 0)
    }

    /// The feeds emptied at once are held back too (FR56), counted on their own, and one feed deleted is sent.
    func testAMassRemovalOfFeedsIsHeldBack() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-mass-feeds")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let library = SyncTestFixtures.library(books: (0..<6).map { _ in SyncTestFixtures.book() })
        let feeds = (0..<6).map { number in
            Feed(
                feedURL: URL(string: "https://example.com/\(number).xml") ?? URL(fileURLWithPath: "/"), folderID: UUID(),
                subscribedDate: Date(timeIntervalSince1970: 1_000)
            )
        }
        _ = try await engine.record(library: library, feeds: feeds)
        try await engine.settleLaunch(library: library, feeds: feeds)
        let emptied = try await engine.record(library: library, feeds: [])
        XCTAssertEqual(emptied.recorded, 0)
        XCTAssertEqual(emptied.heldFeedRemovals, 6)
        XCTAssertEqual(emptied.heldRemovals, 0, "no book was removed")
        let first = try XCTUnwrap(feeds.first)
        let still = await engine.entry(for: .feed(first.id, .presence))
        XCTAssertEqual(still?.value, .bool(true), "nothing was sent")
        // Sync Now confirms them.
        let sent = try await engine.record(library: library, feeds: [], confirming: emptied.heldKeys)
        XCTAssertEqual(sent.heldFeedRemovals, 0)
        XCTAssertEqual(sent.recorded, 6)
    }

    /// One feed deleted, the person's own, is sent at once.
    func testOneFeedRemovalIsSent() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-one-feed")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let feeds = (0..<6).map { number in
            Feed(
                feedURL: URL(string: "https://example.com/\(number).xml") ?? URL(fileURLWithPath: "/"), folderID: UUID(),
                subscribedDate: Date(timeIntervalSince1970: 1_000)
            )
        }
        _ = try await engine.record(library: SyncTestFixtures.library(), feeds: feeds)
        try await engine.settleLaunch(library: SyncTestFixtures.library(), feeds: feeds)
        let removed = try await engine.record(library: SyncTestFixtures.library(), feeds: Array(feeds.dropFirst()))
        XCTAssertEqual(removed.recorded, 1)
        XCTAssertEqual(removed.heldFeedRemovals, 0)
    }

    /// A confirmation is for the removals held when it was given: a different mass removal held later stays held.
    func testAConfirmationIsForTheHeldRemovalsOnly() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-confirm")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let first = (0..<6).map { _ in SyncTestFixtures.book() }
        let second = (0..<6).map { _ in SyncTestFixtures.book() }
        _ = try await engine.record(library: SyncTestFixtures.library(books: first))
        try await engine.settleLaunch(library: SyncTestFixtures.library(books: first))
        let held = try await engine.record(library: SyncTestFixtures.library())
        XCTAssertEqual(held.heldRemovals, 6)

        let sent = try await engine.record(library: SyncTestFixtures.library(), confirming: held.heldKeys)
        XCTAssertEqual(sent.heldRemovals, 0)
        XCTAssertEqual(sent.recorded, 6, "the confirmed removals were sent")

        // Even a queued request with the old confirmation can't send a different batch.
        _ = try await engine.record(library: SyncTestFixtures.library(books: second))
        let other = try await engine.record(library: SyncTestFixtures.library(), confirming: held.heldKeys)
        XCTAssertEqual(other.heldRemovals, 6, "a removal that was not held when Sync Now was pressed is held again")
    }

    /// Confirming a batch once doesn't confirm a second removal of the very same books.
    func testAConfirmationEndsWithItsRun() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-confirm-ends")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let books = (0..<6).map { _ in SyncTestFixtures.book() }
        _ = try await engine.record(library: SyncTestFixtures.library(books: books))
        try await engine.settleLaunch(library: SyncTestFixtures.library(books: books))
        let held = try await engine.record(library: SyncTestFixtures.library())
        let sent = try await engine.record(library: SyncTestFixtures.library(), confirming: held.heldKeys)
        XCTAssertEqual(sent.heldRemovals, 0)
        _ = try await engine.record(library: SyncTestFixtures.library(books: books))
        let again = try await engine.record(library: SyncTestFixtures.library())
        XCTAssertEqual(again.heldRemovals, 6, "the run ended; nothing is confirmed any more")
        XCTAssertEqual(again.recorded, 0)
    }

    /// A snapshot is due after 100 files, counted from the device's own record, so a restart doesn't forget them.
    func testASnapshotIsDueAfterManyFilesEvenAcrossRestarts() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-snapshots")
        let (_, folder) = makeDrive(sandbox)
        let files = local(sandbox, "a")
        var engine = try SyncEngine(local: files, identity: identity())
        _ = try await engine.exchange(in: folder)
        for index in 0..<100 {
            try await engine.recordKeep(true, for: [UUID()])
            if index % 40 == 39 { engine = try SyncEngine(local: files, identity: identity()) }
        }
        _ = try await engine.exchange(in: folder)
        let id = await engine.deviceID
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.deviceFolder(id).path)
        XCTAssertEqual(names.filter { $0.hasSuffix(".snapshot.json") }.count, 2, "the first, and one after 100 files")
    }

    /// What was read is merged and the cursors are saved after the registers, so a crash between them never loses entries.
    func testTheCursorsAreSavedAfterTheRegisters() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-order")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity("Mac", install: "m"))
        let phoneFiles = local(sandbox, "phone")
        let phone = try SyncEngine(local: phoneFiles, identity: identity("iPhone", install: "p"))
        let book = UUID()
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        // Whatever the cursors say was merged is in the saved registers.
        let cursors = phoneFiles.loadCursors()
        XCTAssertFalse(cursors.merged.isEmpty)
        XCTAssertNotNil(phoneFiles.loadRegisters().entries[.book(book, .keep)])
    }

    /// A save that fails after the outbox file was written does not make the next snapshot leave the change out: the
    /// same engine, not restarted, writes a snapshot, and a device that starts at it holds the change.
    func testASnapshotAfterAFailedSaveHoldsTheChange() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-snapshot-after-failed-save")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity("Mac", install: "m"))
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "p"))
        let book = UUID()
        struct Stop: Error {}
        await mac.setStopAfter { step in if step == .outboxWrite { throw Stop() } }
        do {
            try await mac.recordKeep(true, for: [book])
            XCTFail("the save was stopped")
        } catch is Stop {}
        await mac.setStopAfter(nil)

        // Not restarted: its next exchange writes the snapshot a new device starts at.
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let kept = await phone.keptBookIDs()
        XCTAssertEqual(kept, [book], "the snapshot held the change the failed save left in memory")
    }

    /// A restore on the same install and the same incarnation, whose new records reach seqs the folder holds
    /// already with other bytes, is told from a copy of itself: it takes a new identity, and its changes are sent.
    func testARestoreThatRecordsPastTheFoldersNewestSeqIsHeard() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-restore-same-incarnation")
        let (_, folder) = makeDrive(sandbox)
        let originalFiles = local(sandbox, "a")
        let original = try SyncEngine(local: originalFiles, identity: identity())
        for _ in 1...3 { try await original.recordKeep(true, for: [UUID()]) }
        _ = try await original.exchange(in: folder)
        let originalID = await original.deviceID
        let incarnation = try XCTUnwrap(originalFiles.loadDevice()?.incarnation)

        // The library as it was after two files: the same ID and incarnation, an older outbox.
        let restoredFiles = local(try makeSandboxDirectory("sync-engine-restore-older"), "a")
        try restoredFiles.prepare()
        try restoredFiles.saveDevice(SyncDeviceState(deviceID: originalID, incarnation: incarnation, installID: "install-1", lastSeq: 2))
        let restored = try SyncEngine(local: restoredFiles, identity: identity())
        let mine = UUID()
        try await restored.recordKeep(true, for: [mine])
        try await restored.recordKeep(true, for: [UUID()])
        try await restored.recordKeep(true, for: [UUID()])
        // It now sits at seq 5; the folder holds 1 to 4 of the original, whose 3 and 4 are not its own.
        let result = try await restored.exchange(in: folder, readsOthers: false)
        XCTAssertTrue(result.tookNewIdentity)
        let newID = await restored.deviceID
        XCTAssertNotEqual(newID, originalID)
        let published = try FileManager.default.contentsOfDirectory(atPath: folder.deviceFolder(newID).path)
        XCTAssertTrue(published.contains(where: { $0.hasSuffix(".snapshot.json") }), "its state is sent, as a snapshot")
        let ownFolder = try FileManager.default.contentsOfDirectory(atPath: folder.deviceFolder(originalID).path)
        XCTAssertEqual(ownFolder.filter { $0.hasSuffix(".changes.json") }.count, 3, "the original's files were not touched")
    }

    /// The cursors are saved after the registers: a stop between the two saves leaves the merged entries on disk
    /// and the cursors where they were, so the next exchange reads again and loses nothing.
    func testAStopBetweenTheSavesLosesNothing() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-between-saves")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity("Mac", install: "m"))
        let phoneFiles = local(sandbox, "phone")
        let phone = try SyncEngine(local: phoneFiles, identity: identity("iPhone", install: "p"))
        let book = UUID()
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)

        struct Stop: Error {}
        await phone.setStopAfter { step in if step == .registers { throw Stop() } }
        do {
            _ = try await phone.exchange(in: folder)
            XCTFail("the stop was not reached")
        } catch is Stop {}
        XCTAssertTrue(phoneFiles.loadCursors().merged.isEmpty, "the cursors were not saved before the registers")
        XCTAssertNotNil(phoneFiles.loadRegisters().entries[.book(book, .keep)], "the registers already hold what was read")

        // Started afresh, the next exchange reads again and ends with the same state.
        let restarted = try SyncEngine(local: phoneFiles, identity: identity("iPhone", install: "p"))
        _ = try await restarted.exchange(in: folder)
        let kept = await restarted.keptBookIDs()
        XCTAssertEqual(kept, [book])
        XCTAssertFalse(phoneFiles.loadCursors().merged.isEmpty)
    }

    // MARK: - Two devices (these need sync-core's merge)

    /// Keep on All Devices set on one device is kept on the other after both exchange.
    func testKeepCrossesDevices() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-two")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity("Mac", install: "m"))
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "p"))
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)
        let result = try await phone.exchange(in: folder)
        XCTAssertTrue(result.changedKeys.contains(.book(book, .keep)))
        let kept = await phone.keptBookIDs()
        XCTAssertEqual(kept, [book])
        // A second exchange changes nothing, and a later switch off wins.
        let again = try await phone.exchange(in: folder)
        XCTAssertTrue(again.changedKeys.isEmpty)
        try await mac.recordKeep(false, for: [book])
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let after = await phone.keptBookIDs()
        XCTAssertTrue(after.isEmpty)
    }

    /// After a crash that kept an outbox file out of the registers, the next start puts it back.
    func testACrashedRecordIsFoundAtTheNextStart() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-crash")
        let files = local(sandbox, "a")
        let engine = try SyncEngine(local: files, identity: identity())
        try await engine.recordKeep(true, for: [book])
        // The crash: the registers never saw the file.
        try files.saveRegisters(SyncRegisters())
        let restarted = try SyncEngine(local: files, identity: identity())
        let kept = await restarted.keptBookIDs()
        XCTAssertEqual(kept, [book])
    }

    /// A content entry recorded by the backup is handed back as the book's content.
    func testContentIsRecordedAndRead() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-content")
        let engine = try SyncEngine(local: local(sandbox, "a"), identity: identity())
        let content = SyncContent(manifest: "m.manifest.json", format: .epub, dateAdded: Date(timeIntervalSince1970: 100), md5Hash: "abc", totalWordCount: 5, audioDuration: nil)
        try await engine.recordContent(content, for: book)
        let contents = await engine.contents()
        XCTAssertEqual(contents[book], content)
    }

    /// Older devices project the content entry through their own list
    /// of fields. An extra one would be stripped and sent back as a new
    /// file. Check both the old wire value and a new device's import (FU126).
    func testAnEditedAudioBackupStillHasTheOlderContentFields() async throws {
        let sandbox = try makeSandboxDirectory("sync-edited-import")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity())
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("Phone", install: "other"))
        var row = SyncTestFixtures.book(format: .audio, md5: "import")
        row.takeEditedAudioHash("cut")
        let library = Library(books: [row])
        try await mac.record(library: library)
        let version = SyncContent(manifest: "recording", of: row)
        try await mac.recordContent(version, for: row.id)
        let sent = await mac.entry(for: .book(row.id, .content))
        var legacy = version
        legacy.audioImportHash = nil
        XCTAssertEqual(sent?.value, SyncValueCoding.json(legacy))
        try await phone.record(library: Library())
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let landed = await phone.application(for: Library(), voices: nil)
        let received = try XCTUnwrap(landed.booksToAdd.first)
        XCTAssertEqual(received.content, version)
        XCTAssertEqual(received.book.audioImportHash, "import")
        try await phone.didApply(landed, keys: landed.appliedKeys)
        let other = Library(books: [received.book])
        try await phone.settleLaunch(library: other)
        let again = try await phone.record(library: other)
        XCTAssertEqual(again.recorded, 0)
        // A legacy update to the transcript carries only the old fields.
        legacy.manifest = "transcript"
        try await mac.recordContent(legacy, for: row.id)
        let updated = await mac.contents()
        XCTAssertEqual(updated[row.id]?.audioImportHash, "import")
        // Another recording must not inherit the first one's import.
        legacy.manifest = "replacement"
        legacy.md5Hash = "other"
        try await mac.recordContent(legacy, for: row.id)
        let replaced = await mac.contents()
        XCTAssertNil(replaced[row.id]?.audioImportHash)
    }

    /// An old backup hides the edited copy on the device with the archive.
    /// A correction may change neither its age nor its files (FU126).
    func testAnOlderBackupCanIdentifyItsEditedTracksWithoutAnotherSave() async throws {
        let sandbox = try makeSandboxDirectory("sync-archive-correction")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity())
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("Phone", install: "other"))
        let original = SyncTestFixtures.book(format: .audio, md5: "archive")
        var edited = original.withID(UUID())
        let here = Library(books: [original])
        let old = SyncContent(manifest: "old edit", of: edited)
        try await mac.record(library: Library(books: [edited]))
        try await mac.recordContent(old, for: edited.id)
        let key = SyncKey.book(edited.id, .content)
        let before = await mac.entry(for: key)
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let missed = await phone.application(for: here, voices: nil)
        XCTAssertTrue(missed.booksToAdd.isEmpty)

        edited.md5Hash = "cut"
        try await mac.correctAudioChecksum(of: edited, in: old)
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let result = await phone.application(for: here, voices: nil)
        let offered = try XCTUnwrap(result.booksToAdd.first)
        XCTAssertEqual(offered.book.id, edited.id)
        XCTAssertEqual(offered.book.md5Hash, "cut")
        XCTAssertEqual(offered.book.audioImportHash, "archive")
        let after = await phone.entry(for: key)
        XCTAssertEqual(before, after)
        let hint = await phone.entry(for: .audioChecksums(edited.id))
        XCTAssertEqual(hint?.stamp, before?.stamp)
        // A different backup can have the old archive's checksum again.
        // Neither the hint nor a correction still in flight applies to it.
        var replaced = old
        replaced.manifest = "later"
        try await mac.recordContent(replaced, for: edited.id)
        try await mac.correctAudioChecksum(of: edited, in: old)
        let current = await mac.contents()
        XCTAssertEqual(current[edited.id], replaced)
    }

    /// Another device removed one of two books. Its content stays in the registers, but it is none of the contents that
    /// the library brings lost packages back from (B173): a placeholder would give the removed book a file again.
    func testTheContentOfARemovedBookBringsNoPackageBack() async throws {
        let sandbox = try makeSandboxDirectory("sync-engine-listed-contents")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity("Mac"))
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "install-2"))
        let kept = SyncTestFixtures.book(title: "Kept"), removed = SyncTestFixtures.book(title: "Removed")
        try await mac.record(library: SyncTestFixtures.library(books: [kept, removed]))
        for book in [kept, removed] { try await mac.recordContent(SyncTestFixtures.content(of: book), for: book.id) }
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let before = await phone.contentsOfBooksNotRemoved()
        XCTAssertEqual(Set(before.keys), [kept.id, removed.id])

        try await mac.record(library: SyncTestFixtures.library(books: [kept]))
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let after = await phone.contentsOfBooksNotRemoved()
        XCTAssertEqual(after, [kept.id: SyncTestFixtures.content(of: kept)])
        let all = await phone.contents()
        XCTAssertEqual(Set(all.keys), [kept.id, removed.id], "the removed book's content is still on record")
    }
}
