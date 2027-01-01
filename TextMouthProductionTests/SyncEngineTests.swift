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

    // MARK: - An older library.json put back from a backup (B120)

    /// Makes this test's private library the one that joined the store. No drive, network or running sync is needed.
    @MainActor
    private func joinedLibrary() throws -> SyncLocalFiles {
        let root = try makeCurrentDataDirectory("Older Index")
        let preferences = TextMouthRuntime.current.preferences
        preservePreferences(SyncPreferences.keys)
        let store = UUID()
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        SyncPreferences.storeID.write(store, to: preferences)
        return SyncLocalFiles(dataDirectory: root, storeID: store)
    }

    /// A book with its package in the test's own library, as an import leaves it.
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

    /// Changes the book `id` of `library` as TextMouth does: its row, and the record in its package.
    private func edit(_ id: UUID, of library: inout Library, _ change: (inout Book) -> Void) throws {
        library.edit(id, change)
        try library.books.first { $0.id == id }?.saveBookInfoThrowing()
    }

    /// Saves `library` as this device's index and records it, as the sync does soon after, and returns the file.
    @MainActor @discardableResult
    private func keep(_ library: Library, in engine: SyncEngine, feeds: [Feed]? = nil) async throws -> Data {
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library, feeds: feeds)
        return try Data(contentsOf: TextMouthPaths.libraryIndexFile)
    }

    /// The library as a launch has it that finds `index` as library.json, or the file there. What the launch saves is on
    /// the disk then.
    @MainActor
    private func launched(with index: Data? = nil) throws -> Library {
        try index?.write(to: TextMouthPaths.libraryIndexFile, options: .atomic)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        LibraryPersistenceService.flushPendingSave()
        return model.library
    }

    /// How much of `library` the sync's first recording after a launch sends.
    @MainActor
    private func sentAfterLaunch(_ library: Library, from files: SyncLocalFiles, feeds: [Feed]? = nil) async throws -> Int {
        let engine = try SyncEngine(local: files, identity: identity())
        return try await engine.record(library: library, feeds: feeds, removalIDs: files.removalIDs()).recorded
    }

    /// One book, saved and recorded twice, the second time with a speed of 214, and a copy of the first index.
    @MainActor
    private func twoRecordedIndexes() async throws -> (files: SyncLocalFiles, book: Book, copy: Data) {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let book = try packagedBook("Read here")
        var library = Library(books: [book])
        let copy = try await keep(library, in: engine)
        try edit(book.id, of: &library) { $0.localWPM = 214 }
        try await keep(library, in: engine)
        return (files, book, copy)
    }

    /// An older library.json put back by hand undoes nothing that the sync knows. Before B120 the first recording sent its
    /// title, speed, folder and list as the newest choices. All is right before that recording, so without a connection too.
    @MainActor
    func testAnOlderIndexGivesWayToThePackagesAndTheLastRecord() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let shelf = BookFolder(name: "Before")
        let first = try packagedBook("First"), second = try packagedBook("Second")
        var library = Library(books: [first, second], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [first.id, second.id])
        library.folderSortSettings[shelf.name] = FolderSortSetting(sortField: .author, sortAscending: false)
        let copy = try await keep(library, in: engine)

        try edit(first.id, of: &library) {
            $0.title = "Revised"
            $0.markEditedByHand([.title])
            $0.localWPM = 241
            $0.manualSortOrder = 8
        }
        try library.renameFolderThrowing(id: shelf.id, to: "After")
        library.readingList = ReadingList(bookIDs: [second.id, first.id], continuation: .stop, removesFinished: true)
        try await keep(library, in: engine)

        // The second launch finds what the first one saved, and makes nothing again.
        for index in [copy, nil] {
            let restored = try launched(with: index)
            let row = try XCTUnwrap(restored.books.first { $0.id == first.id })
            XCTAssertEqual(row.title, "Revised")
            XCTAssertEqual(row.localWPM, 241)
            XCTAssertEqual(row.manualSortOrder, 8)
            XCTAssertEqual(row.fileLocation, first.fileLocation)
            XCTAssertEqual(restored.folders.map(\.id), [shelf.id])
            XCTAssertEqual(restored.folders.map(\.name), ["After"])
            XCTAssertEqual(restored.folderSortSettings, library.folderSortSettings)
            XCTAssertEqual(restored.readingList, library.readingList)
            XCTAssertEqual(files.indexNumber, 3)
            let sent = try await sentAfterLaunch(restored, from: files)
            XCTAssertEqual(sent, 0, "Nothing of the copy may travel")
        }
    }

    /// A book removed since the copy was made stays away, and one added since is there, though a second copy of a file.
    /// The removed one's files put back from the Trash make it a book again, here and on every device.
    @MainActor
    func testAnOlderIndexFollowsWhatWasRemovedAddedAndPutBack() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let kept = try packagedBook("Kept"), gone = try packagedBook("Removed")
        let copy = try await keep(Library(books: [kept, gone], readingList: ReadingList(bookIDs: [gone.id, kept.id])), in: engine)
        let trash = TextMouthPaths.root.appendingPathComponent("Trash.tmb", isDirectory: true)
        try FileManager.default.moveItem(at: gone.tmbDirectory, to: trash)
        let added = try packagedBook("Added", checksum: kept.md5Hash)
        try await keep(Library(books: [kept, added], readingList: ReadingList(bookIDs: [added.id, kept.id])), in: engine)
        XCTAssertEqual(files.loadRegisters().entries[.book(gone.id, .presence)]?.value, .null)

        for index in [copy, nil] {
            let restored = try launched(with: index)
            XCTAssertEqual(Set(restored.books.map(\.id)), [kept.id, added.id])
            XCTAssertEqual(restored.readingList.bookIDs, [added.id, kept.id])
            let sent = try await sentAfterLaunch(restored, from: files)
            XCTAssertEqual(sent, 0)
        }
        try FileManager.default.moveItem(at: trash, to: gone.tmbDirectory)
        let returned = try launched(with: copy)
        XCTAssertEqual(Set(returned.books.map(\.id)), [kept.id, added.id, gone.id])
        XCTAssertEqual(returned.readingList.bookIDs, [added.id, kept.id])
        _ = try await sentAfterLaunch(returned, from: files)
        XCTAssertEqual(files.loadRegisters().entries[.book(gone.id, .presence)]?.value, .bool(true))
    }

    /// A book is found by its ID: in the folder it was moved to, though an import has its old place now, and in the package
    /// that Replace Existing made for it.
    @MainActor
    func testAnOlderIndexFollowsBooksMovedAndReplacedSince() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        var moved = try packagedBook("Moved"), replaced = try packagedBook("First edition")
        let copy = try await keep(Library(books: [moved, replaced]), in: engine)

        let oldPlace = moved.tmbDirectory
        let folder = BookFolder(name: "Plays")
        moved.folderPath = folder.fullPath
        let newPlace = moved.tmbDirectory
        try FileManager.default.createDirectory(at: newPlace.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: oldPlace, to: newPlace)
        moved.nameFile(in: newPlace)
        try moved.saveBookInfoThrowing()
        let added = try packagedBook("Added", packageName: moved.tmbDirectoryName)
        let aside = TextMouthPaths.root.appendingPathComponent("Aside.tmb", isDirectory: true)
        try FileManager.default.moveItem(at: replaced.tmbDirectory, to: aside)
        replaced = try packagedBook("Second edition", packageName: "Second.tmb", id: replaced.id)
        let latest = Library(books: [moved, added, replaced], folders: [folder])
        try await keep(latest, in: engine)

        let restored = try launched(with: copy)
        XCTAssertEqual(restored.books.count, latest.books.count)
        for book in latest.books {
            let row = try XCTUnwrap(restored.books.first { $0.id == book.id })
            XCTAssertEqual(row.title, book.title)
            XCTAssertEqual(row.fileLocation, book.fileLocation)
        }
        XCTAssertEqual(restored.folders.map(\.id), [folder.id])
        let sent = try await sentAfterLaunch(restored, from: files)
        XCTAssertEqual(sent, 0)
    }

    /// A removal that waits to be sent is sent, also when an import has the name of the book's package now. One that a stop
    /// cut short, with the book's files still there, costs no book.
    @MainActor
    func testAnOlderIndexNeitherUndoesNorFinishesARemoval() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let gone = try packagedBook("Moved"), stillHere = try packagedBook("Stayed")
        var library = Library(books: [gone, stillHere])
        let copy = try await keep(library, in: engine)
        library.readingList = ReadingList(bookIDs: [gone.id, stillHere.id])
        try await keep(library, in: engine)
        let aside = TextMouthPaths.root.appendingPathComponent("Aside.tmb", isDirectory: true)
        try files.removing(gone.id, at: Date()) { try FileManager.default.moveItem(at: gone.tmbDirectory, to: aside) }
        try files.removing(stillHere.id, at: Date()) {}
        let imported = try packagedBook("Imported since", packageName: gone.tmbDirectoryName)

        let restored = try launched(with: copy)
        XCTAssertEqual(Set(restored.books.map(\.id)), [stillHere.id, imported.id])
        XCTAssertEqual(restored.readingList.bookIDs, [stillHere.id])
        _ = try await sentAfterLaunch(restored, from: files)
        let entries = files.loadRegisters().entries
        XCTAssertEqual(entries[.book(gone.id, .presence)]?.value, .null)
        XCTAssertEqual(entries[.book(stillHere.id, .presence)]?.value, .bool(true))
        XCTAssertEqual(entries[.book(imported.id, .presence)]?.value, .bool(true))
        XCTAssertEqual(try Data(contentsOf: imported.bookFileURL), Data("Imported since".utf8))
    }

    /// A book whose files are still in the cloud has its package here, and is back at once. One without a package, and a web
    /// page that was never loaded, are not sent as removed. The next sync brings them.
    @MainActor
    func testAnOlderIndexLeavesBooksThatAreNotHereToTheNextSync() async throws {
        let files = try joinedLibrary()
        let store = try XCTUnwrap(SyncPreferences.storeID.read(from: TextMouthRuntime.current.preferences))
        let engine = try SyncEngine(local: files, identity: identity())
        let copy = try await keep(Library(), in: engine)
        var row = SyncTestFixtures.book(title: "On another device")
        row.tmbDirectoryName = ""
        let content = SyncTestFixtures.content(of: row, manifest: "0123abcd.manifest.json")
        var away = try SyncPlaceholder.makePackage(for: SyncNewBook(book: row, content: content), storeID: store)
        away.localWPM = 252
        try away.saveBookInfoThrowing()
        var page = SyncTestFixtures.book(title: "A scheduled page", format: .html)
        page.tmbDirectoryName = ""
        page.webSource = WebSource(address: try XCTUnwrap(URL(string: "https://example.com/issue")))
        page.webSource?.reloadHours = 24
        page.webSource?.awaitsFirstLoad = true
        let web = try SyncPlaceholder.makeWebPackage(for: page)
        let absent = SyncTestFixtures.book(title: "Not here")
        try await keep(Library(books: [away, web, absent], readingList: ReadingList(bookIDs: [absent.id, away.id])), in: engine)
        try await engine.recordContent(content, for: away.id)
        try await engine.recordContent(SyncTestFixtures.content(of: absent), for: absent.id)

        let restored = try launched(with: copy)
        XCTAssertEqual(restored.books.map(\.id), [away.id])
        XCTAssertEqual(restored.books.first?.localWPM, 252)
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: away.tmbDirectory, contentFile: away.bookFileURL))
        XCTAssertEqual(restored.readingList.bookIDs, [away.id])
        let next = try SyncEngine(local: files, identity: identity())
        let result = try await next.record(library: restored, removalIDs: [])
        XCTAssertEqual(result.recorded, 0)
        let apply = await next.application(for: restored, voices: nil)
        XCTAssertEqual(apply.booksToAdd.map(\.book.id), [absent.id])
        XCTAssertEqual(apply.webBooksToAdd.map(\.id), [web.id])
        XCTAssertEqual(apply.library.readingList.bookIDs, [absent.id, away.id])
    }

    /// A package whose record can't be read says nothing newer, so its book stays as the copy has it.
    @MainActor
    func testAnOlderIndexKeepsTheRowOfABookWhoseRecordCannotBeRead() async throws {
        let pair = try await twoRecordedIndexes()
        try Data("{".utf8).write(to: TextMouthPaths.bookInfoPath(in: pair.book.tmbDirectory))
        let restored = try launched(with: pair.copy)
        XCTAssertEqual(restored.books.map(\.id), [pair.book.id])
        XCTAssertEqual(restored.books.first?.fileLocation, pair.book.fileLocation)
    }

    /// Try Again and a data directory that comes back while TextMouth runs read an older index as a launch does. What was
    /// read meanwhile stays.
    @MainActor
    func testTryAgainAndADirectoryThatReturnsReadAnOlderIndexAsALaunchDoes() async throws {
        let pair = try await twoRecordedIndexes()
        let index = TextMouthPaths.libraryIndexFile
        try Data("{".utf8).write(to: index, options: .atomic)
        defer { LibraryPersistenceService.resumeIndexWrites() }
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.indexRecovery)
        model.persistReadingPosition(bookID: pair.book.id, position: ReadingPosition(characterOffset: 9))
        try pair.copy.write(to: index, options: .atomic)
        XCTAssertEqual(model.retryLibraryIndex(), .restored(bookCount: 1))
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(pair.files.indexNumber, 3)
        XCTAssertEqual(model.library.books.first?.localWPM, 214)
        XCTAssertEqual(model.library.books.first?.readingPosition?.characterOffset, 9)

        try pair.copy.write(to: index, options: .atomic)
        model.reloadLibraryAfterDataDirectoryReturned()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(pair.files.indexNumber, 3, "nothing was recorded since, so the record's number is the last one known")
        XCTAssertEqual(model.library.books.first?.localWPM, 214)
        XCTAssertEqual(model.library.books.first?.readingPosition?.characterOffset, 9)
    }

    /// Without a connection each launch goes on from the one before. Only the first makes the library again, and what the
    /// listener changes then is kept and recorded as ever.
    @MainActor
    func testTenLaunchesOfflineAfterAnOlderIndexKeepEachChange() async throws {
        let pair = try await twoRecordedIndexes()
        for launch in 0..<10 {
            var library = try launched(with: launch == 0 ? pair.copy : nil)
            XCTAssertEqual(pair.files.indexNumber, Int64(3 + launch))
            XCTAssertEqual(library.books.first?.localWPM, Double(214 + launch))
            XCTAssertEqual(library.folders.count, launch)
            let sent = try await sentAfterLaunch(library, from: pair.files)
            XCTAssertEqual(sent, 0)
            try edit(pair.book.id, of: &library) { $0.localWPM = Double(215 + launch) }
            library.folders.append(BookFolder(name: "Made at launch \(launch)"))
            try await keep(library, in: SyncEngine(local: pair.files, identity: identity()))
        }
    }

    /// What is recorded after a save that failed is newer than the file. In 0.6.17 the next launch sent the file's older
    /// values over it.
    @MainActor
    func testARecordMadeAfterAFailedSaveIsNewerThanTheFile() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let book = try packagedBook("Read here"), shelf = BookFolder(name: "Before")
        var library = Library(books: [book], folders: [shelf])
        try await keep(library, in: engine)
        try edit(book.id, of: &library) { $0.localWPM = 214 }
        try library.renameFolderThrowing(id: shelf.id, to: "After")
        let root = TextMouthPaths.root.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root)
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(library))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root)
        try await engine.record(library: library)

        let restored = try launched()
        XCTAssertEqual(restored.books.first?.localWPM, 214)
        XCTAssertEqual(restored.folders.map(\.name), ["After"])
        let sent = try await sentAfterLaunch(restored, from: files)
        XCTAssertEqual(sent, 0)
    }

    /// A feed's own index that can't be written ends the save before library.json is tried. That file is as old then as after
    /// its own failure: up to 0.6.19 the next launch sent its values over the listener's on every device (B120). The next
    /// save writes it, also when all of it is as the file had it.
    @MainActor
    func testARecordMadeAfterAFeedsIndexFailedIsNewerThanTheFile() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let feedID = UUID(), shelf = BookFolder(name: "Before")
        let book = try packagedBook("Read here"), episode = try packagedBook("Episode", feedID: feedID)
        var library = Library(books: [book, episode], folders: [shelf])
        let first = library
        try await keep(library, in: engine)
        XCTAssertEqual(files.indexNumber, 1)

        // Only the feed's folder refuses, as one that is locked or gone from a cloud drive does.
        library.edit(episode.id) { $0.readingPosition = ReadingPosition(characterOffset: 57) }
        let feedFolder = FeedPaths.itemsFolder(of: feedID, in: TextMouthPaths.root).path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: feedFolder)
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(library))
        XCTAssertEqual(files.indexNumber, 1, "library.json misses nothing yet")
        try edit(book.id, of: &library) { $0.localWPM = 214 }
        try library.renameFolderThrowing(id: shelf.id, to: "After")
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(library))
        try await engine.record(library: library)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: feedFolder)

        let restored = try launched()
        XCTAssertEqual(restored.books.first { $0.id == book.id }?.localWPM, 214)
        XCTAssertEqual(restored.folders.map(\.name), ["After"])
        let sent = try await sentAfterLaunch(restored, from: files)
        XCTAssertEqual(sent, 0)

        // A change that is taken back after such a failure leaves the file with a number of its own.
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(first))
        let number = try XCTUnwrap(files.indexNumber)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: feedFolder)
        XCTAssertFalse(LibraryPersistenceService.saveAndWait(library))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: feedFolder)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(first))
        XCTAssertEqual(files.indexNumber, number + 2)
        XCTAssertEqual(Library.IndexNumber.find(in: try Data(contentsOf: TextMouthPaths.libraryIndexFile))?.number, number + 2)
    }

    /// The values another device sent are in the index before the record names them. A stop between the two finds a newer
    /// index, never an older one.
    @MainActor
    func testAppliedValuesDateTheIndexThatLanded() async throws {
        let files = try joinedLibrary()
        let row = SyncTestFixtures.book()
        let library = Library(books: [row])
        let engine = try SyncEngine(local: files, identity: identity())
        try await keep(library, in: engine)
        var registers = files.loadRegisters()
        let title = SyncTestFixtures.entry(.book(row.id, .title), .string("Elsewhere"), wall: 9_000_000_000_000, byHand: true)
        registers.merge([title])
        try files.saveRegisters(registers)
        let receiving = try SyncEngine(local: files, identity: identity())
        let application = await receiving.application(for: library, voices: nil)
        XCTAssertEqual(application.library.books.first?.title, "Elsewhere")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(application.library))
        XCTAssertEqual(files.loadBaseline().indexNumber, 1)
        XCTAssertEqual(try launched().books.first?.title, "Elsewhere")
        try await receiving.didApply(application, keys: application.appliedKeys)
        XCTAssertEqual(files.loadBaseline().indexNumber, 2)
        XCTAssertEqual(files.loadBaseline().values[title.key], title.value)
    }

    /// The number is this device's own: its record has it, and nothing that another device reads.
    @MainActor
    func testTheNumberStaysOnThisDevice() async throws {
        let pair = try await twoRecordedIndexes()
        let preferences = TextMouthRuntime.current.preferences
        XCTAssertEqual(SyncLocalFiles.recordedIndexNumber(in: TextMouthPaths.root, preferences: preferences), 2)
        let (drive, folder) = makeDrive(try makeSandboxDirectory("Number Stays"))
        let engine = try SyncEngine(local: pair.files, identity: identity())
        _ = try await engine.exchange(in: folder)
        let own = folder.deviceFolder(await engine.deviceID)
        let sent = try drive.list(own).map { try Data(contentsOf: own.appendingPathComponent($0.name)) }
        XCTAssertGreaterThan(sent.count, 1)
        for file in try sent + [SyncFormats.encode(pair.files.loadRegisters())] {
            XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("indexNumber"))
        }

        // An engine beside a library that isn't open here has no index to name.
        let other = local(try makeSandboxDirectory("another-library"), "other")
        try await SyncEngine(local: other, identity: identity()).record(library: Library(books: [pair.book]))
        XCTAssertNil(other.loadBaseline().indexNumber)
    }

    /// A copy from before 0.6.19 has no number, and is older than any record that has one. A record from before then says
    /// nothing, and the index counts as it did.
    @MainActor
    func testACopyWithoutANumberIsOlderAndARecordWithoutOneSaysNothing() async throws {
        let pair = try await twoRecordedIndexes()
        XCTAssertEqual(try launched(with: Library.IndexNumber.removed(from: pair.copy)).books.first?.localWPM, 214)
        XCTAssertEqual(pair.files.indexNumber, 3)

        var record = pair.files.loadBaseline()
        record.indexNumber = nil
        try pair.files.saveBaseline(record)
        XCTAssertNil(try launched(with: pair.copy).books.first?.localWPM)
    }

    /// Only the record of the store joined now, in the library open now, can call an index older. With sync off none of its
    /// files is read (R1), and a data directory put back whole has a record of its own age.
    @MainActor
    func testNoOtherRecordMakesAnIndexOlder() async throws {
        let files = try joinedLibrary()
        let engine = try SyncEngine(local: files, identity: identity())
        let book = try packagedBook("Read here")
        var library = Library(books: [book])
        let copy = try await keep(library, in: engine)
        let whole = try makeDataDirectoryMoveDestination("Whole Directory")
        try FileManager.default.copyItem(at: TextMouthPaths.root, to: whole)
        try edit(book.id, of: &library) { $0.localWPM = 214 }
        try await keep(library, in: engine)

        let preferences = TextMouthRuntime.current.preferences
        let store = SyncPreferences.storeID.read(from: preferences)
        SyncPreferences.storeID.write(UUID(), to: preferences)
        XCTAssertNil(try launched(with: copy).books.first?.localWPM, "another store")
        SyncPreferences.storeID.write(store, to: preferences)
        SyncPreferences.bookmark.write(nil, to: preferences)
        XCTAssertNil(try launched(with: copy).books.first?.localWPM, "sync off")
        SyncPreferences.bookmark.write(Data([1]), to: preferences)
        XCTAssertEqual(try launched(with: copy).books.first?.localWPM, 214)
        StorageBoundary.shared.publish(root: whole)
        XCTAssertNil(try launched().books.first?.localWPM, "the whole directory")
        XCTAssertNil(files.indexNumber)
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

    /// 0.6.17 passes the number through when it saves the library. What the listener changed there is no older copy, and
    /// is still sent.
    @MainActor
    func testAnEditMadeInAnOlderTextMouthIsStillSent() async throws {
        let pair = try await twoRecordedIndexes()
        let index = TextMouthPaths.libraryIndexFile
        var older = try StoredJSON.decoder(isoDates: true).decode(BeforeNumbering.self, from: Data(contentsOf: index))
        older.library.edit(pair.book.id) { $0.localWPM = 259 }
        let edited = try LibraryPersistenceService.encodedIndex(older.library)
        XCTAssertEqual(Library.IndexNumber.find(in: edited)?.number, 2)
        let library = try launched(with: edited)
        XCTAssertEqual(library.books.first?.localWPM, 259)
        let sent = try await sentAfterLaunch(library, from: pair.files)
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(pair.files.loadRegisters().entries[.book(pair.book.id, .rate)]?.value, SyncValueCoding.number(259))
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
        let episode = try packagedBook("Episode", feedID: show.id), book = try packagedBook("Book")
        var library = Library(books: [book, episode], folders: [shelf])
        library.readingList = ReadingList(bookIDs: [book.id, episode.id])
        let copy = try await keep(library, in: engine, feeds: [show])
        let feedIndex = FeedPaths.indexFile(of: show.id, in: TextMouthPaths.root)
        let oldItems = try Data(contentsOf: feedIndex)
        XCTAssertNil(Library.IndexNumber.find(in: oldItems))

        library.edit(episode.id) { $0.readingPosition = ReadingPosition(characterOffset: 57) }
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.libraryIndexFile), copy)
        try library.renameFolderThrowing(id: shelf.id, to: "New folder")
        try await keep(library, in: engine, feeds: [show])
        let latestItems = try Data(contentsOf: feedIndex)
        XCTAssertNotEqual(latestItems, oldItems)
        let restored = try launched(with: copy)
        XCTAssertEqual(restored.folders.map(\.id), [shelf.id])
        XCTAssertEqual(restored.folders.map(\.name), ["New folder"])
        XCTAssertEqual(restored.readingList.bookIDs, [book.id, episode.id])
        XCTAssertEqual(restored.books.first { $0.id == episode.id }?.readingPosition?.characterOffset, 57)
        XCTAssertEqual(try Data(contentsOf: feedIndex), latestItems)

        // Only the episode goes back. Its row has never been a change to send.
        try oldItems.write(to: feedIndex, options: .atomic)
        let again = try launched()
        XCTAssertNil(try XCTUnwrap(again.books.first { $0.id == episode.id }).readingPosition)
        let sent = try await sentAfterLaunch(again, from: files, feeds: [show])
        XCTAssertEqual(sent, 0)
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
        try await keep(library, in: engine)
        library.readingList = ReadingList(bookIDs: [second.id, first.id])
        try await keep(library, in: engine)
        try Data("{".utf8).write(to: TextMouthPaths.libraryIndexFile, options: .atomic)
        defer { LibraryPersistenceService.resumeIndexWrites() }
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.readingList, library.readingList)
        guard case .stillUnreadable = model.retryLibraryIndex() else { return XCTFail("Still damaged") }
        model.library.readingList = ReadingList(bookIDs: [first.id])
        guard case .rebuilt = model.rebuildLibraryIndex() else { return XCTFail("Rebuild failed") }
        XCTAssertEqual(files.indexNumber, 3)
        let again = try launched()
        XCTAssertEqual(again.readingList.bookIDs, [first.id])
        _ = try await sentAfterLaunch(again, from: files)
        XCTAssertNil(files.loadBaseline().values[.readingList(book: second.id)])
    }

    /// A library made again because library.json is gone counts on from the record too, or the launch after that would take
    /// its index for an older one.
    @MainActor
    func testTheIndexMadeForAMissingOneCountsOnFromTheRecord() async throws {
        let pair = try await twoRecordedIndexes()
        // A new process remembers no number.
        let root = TextMouthPaths.root
        _ = try makeCurrentDataDirectory("Between Launches")
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library()))
        StorageBoundary.shared.publish(root: root)
        try FileManager.default.removeItem(at: TextMouthPaths.libraryIndexFile)
        XCTAssertNil(pair.files.indexNumber)
        XCTAssertEqual(try launched().books.first?.localWPM, 214)
        XCTAssertEqual(pair.files.indexNumber, 3)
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
        let published = try SyncFormats.decodeDeviceFile(data)
        XCTAssertEqual(published.name, "Mac")
        XCTAssertEqual(published.lastSeq, 1, "the device still advertises the sequence from before its first snapshot")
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

    /// Both snapshots predate the Keep and the removal. The peer sends nothing further, so the only way to
    /// recover either entry after losing the registers is to read past its old snapshot again (B418).
    func testMissingRegistersRecoverKeepAndRemovalFromAnUnchangedPeer() async throws {
        let sandbox = try makeSandboxDirectory("sync-missing-registers")
        let (_, folder) = makeDrive(sandbox)
        let sender = local(sandbox, "mac")
        let receiver = local(sandbox, "phone")
        let mac = try SyncEngine(local: sender, identity: identity())
        let phoneID = identity("iPhone", install: "p")
        let phone = try SyncEngine(local: receiver, identity: phoneID)
        let removed = SyncTestFixtures.book()
        let library = SyncTestFixtures.library(books: [removed])
        try await mac.record(library: library)
        try await phone.record(library: library)
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let oldSnapshot = try XCTUnwrap(sender.loadDevice()?.lastSnapshotSeq)
        let localSnapshot = try XCTUnwrap(receiver.loadDevice()?.lastSnapshotSeq)

        try await mac.recordKeep(true, for: [book])
        try await mac.record(library: SyncTestFixtures.library())
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let original = receiver.loadRegisters()
        let cursors = receiver.loadCursors()
        let peer = await mac.deviceID
        XCTAssertGreaterThan(try XCTUnwrap(cursors.merged[peer]), oldSnapshot)
        XCTAssertEqual(sender.loadDevice()?.lastSnapshotSeq, oldSnapshot)
        XCTAssertEqual(receiver.loadDevice()?.lastSnapshotSeq, localSnapshot)
        XCTAssertEqual(original.entries[.book(book, .keep)]?.value, .bool(true))
        XCTAssertEqual(original.entries[.book(removed.id, .presence)]?.value, .null)

        // Only the receiving registers disappear. In particular its peer cursor survives the loss.
        try FileManager.default.removeItem(at: receiver.registersURL)
        let reopened = try SyncEngine(local: receiver, identity: phoneID)
        let recovered = try await reopened.exchange(in: folder)
        XCTAssertTrue(recovered.changedKeys.contains(.book(book, .keep)))
        XCTAssertEqual(receiver.loadRegisters(), original)
        XCTAssertEqual(receiver.loadCursors(), cursors)
        let again = try SyncEngine(local: receiver, identity: phoneID)
        let next = try await again.exchange(in: folder)
        XCTAssertTrue(next.read.entries.isEmpty, "a sound register file keeps its cursors")
    }

    /// An offline edit can save rebuilt registers before any read of the peer. Even a restart at that point
    /// must still retry the missing file, without sending the library again or losing the local edit (B418).
    func testDamagedRegistersStillRetryAfterAnOfflineEditAndRestart() async throws {
        let sandbox = try makeSandboxDirectory("sync-damaged-registers")
        let (drive, folder) = makeDrive(sandbox)
        let receiver = local(sandbox, "phone")
        let phoneID = identity("iPhone", install: "p")
        let phone = try SyncEngine(local: receiver, identity: phoneID)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity())
        let library = SyncTestFixtures.library(books: [SyncTestFixtures.book()])
        try await phone.record(library: library)
        _ = try await phone.exchange(in: folder)
        _ = try await mac.exchange(in: folder)
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)
        _ = try await phone.exchange(in: folder)
        let peer = await mac.deviceID
        XCTAssertEqual(receiver.loadCursors().merged[peer], 2)
        let baseline = receiver.loadBaseline()

        try Data([0]).write(to: receiver.registersURL)
        let change = SyncNames.changeFile(seq: 2, kind: .changes)
        drive.setNotDownloaded(change)
        drive.setOffline(true)
        let offline = try SyncEngine(local: receiver, identity: phoneID)
        let mine = UUID()
        try await offline.recordKeep(true, for: [mine])
        XCTAssertEqual(receiver.loadRegisters().entries[.book(mine, .keep)]?.value, .bool(true))
        XCTAssertEqual(receiver.loadBaseline(), baseline)
        let restarted = try SyncEngine(local: receiver, identity: phoneID)
        let unchanged = try await restarted.record(library: library)
        XCTAssertEqual(unchanged.recorded, 0)
        let waiting = try await restarted.exchange(in: folder)
        XCTAssertTrue(waiting.read.sawOffline)
        XCTAssertEqual(receiver.loadCursors().merged[peer], 1)

        drive.setOffline(false)
        drive.setNotDownloaded(change, false)
        _ = try await restarted.exchange(in: folder)
        let kept = await restarted.keptBookIDs()
        XCTAssertEqual(kept, [book, mine])
        XCTAssertEqual(receiver.loadCursors().merged[peer], 2)
    }

    /// Registers put back from a backup lack what a peer sent since, and the cursors beside them are newer. What they lack
    /// is read again, after an offline choice made here and a restart too, whether TextMouth 0.6.21 wrote them or this one (B485).
    func testOlderRegistersReadThePeersChangesAgain() async throws {
        let sandbox = try makeSandboxDirectory("sync-older-registers")
        let (_, folder) = makeDrive(sandbox)
        let files = local(sandbox, "phone"), phoneID = identity("iPhone", install: "p")
        let phone = try SyncEngine(local: files, identity: phoneID)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity())
        for engine in [mac, phone] { _ = try await engine.exchange(in: folder) }
        let older = try Data(contentsOf: files.registersURL)
        try await mac.recordKeep(true, for: [book])
        for engine in [mac, phone] { _ = try await engine.exchange(in: folder) }

        // As TextMouth 0.6.21 and earlier saved them.
        var earliest = try XCTUnwrap(JSONSerialization.jsonObject(with: older) as? [String: Any])
        earliest["cursors"] = nil
        var mine: Set<UUID> = []
        for registers in [older, try JSONSerialization.data(withJSONObject: earliest)] {
            try registers.write(to: files.registersURL)
            let offline = try SyncEngine(local: files, identity: phoneID)
            let choice = UUID()
            mine.insert(choice)
            try await offline.recordKeep(true, for: [choice])
            let reopened = try SyncEngine(local: files, identity: phoneID)
            _ = try await reopened.exchange(in: folder)
            let kept = await reopened.keptBookIDs()
            XCTAssertEqual(kept, mine.union([book]))
            let next = try await SyncEngine(local: files, identity: phoneID).exchange(in: folder)
            XCTAssertTrue(next.read.entries.isEmpty, "what the registers hold is read once")
        }
    }

    /// A change file that had not been sent is gone, or a power cut left nothing in it, and the device's own state is older.
    /// Sync opens all the same, offline too, and uses no number twice. Another device gets every choice and waits for none (B495).
    func testALostOutboxFileKeepsItsNumberAndASnapshotTakesItsPlace() async throws {
        for left in [nil, Data()] {
            let sandbox = try makeSandboxDirectory("sync-lost-outbox-file")
            let (_, folder) = makeDrive(sandbox)
            let files = local(sandbox, "mac")
            var mac = try SyncEngine(local: files, identity: identity())
            _ = try await mac.exchange(in: folder)
            let older = try Data(contentsOf: files.deviceURL)
            try await mac.recordKeep(true, for: [book])
            try older.write(to: files.deviceURL)
            let change = files.outboxFolder.appendingPathComponent(SyncNames.changeFile(seq: 2, kind: .changes))
            if let left { try left.write(to: change) } else { try FileManager.default.removeItem(at: change) }

            for _ in 0..<2 { mac = try SyncEngine(local: files, identity: identity()) }
            XCTAssertEqual(files.loadDevice()?.lastSeq, 2)
            let later = UUID()
            try await mac.recordKeep(true, for: [later])
            let sent = try await mac.exchange(in: folder)
            XCTAssertFalse(sent.tookNewIdentity)
            let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "p"))
            let received = try await phone.exchange(in: folder)
            XCTAssertTrue(received.read.notArrived.isEmpty)
            let kept = await phone.keptBookIDs()
            XCTAssertEqual(kept, [book, later])
            let pending = await mac.outboxStatus()
            XCTAssertFalse(pending.needsCopy)
        }
    }

    /// The change file is gone here, but its copy is in the folder: TextMouth stopped before it noted that, or an older note
    /// was put back. The copy is this device's own, so it goes on as it was, with what the copy holds, also where a quit only
    /// sends and the next start has just the saved files (B495).
    func testALostOutboxFileIsTakenFromItsCopyInTheFolder() async throws {
        let sandbox = try makeSandboxDirectory("sync-lost-outbox-file-sent")
        let (drive, folder) = makeDrive(sandbox)
        let files = local(sandbox, "mac")
        let mac = try SyncEngine(local: files, identity: identity())
        _ = try await mac.exchange(in: folder)
        let registers = try Data(contentsOf: files.registersURL)
        try await mac.recordKeep(true, for: [book])
        let index = try Data(contentsOf: files.outboxIndexURL)
        _ = try await mac.exchange(in: folder)
        let copied = drive.copiedNames
        try index.write(to: files.outboxIndexURL)
        try registers.write(to: files.registersURL)
        try FileManager.default.removeItem(at: files.outboxFolder.appendingPathComponent(SyncNames.changeFile(seq: 2, kind: .changes)))

        let reopened = try SyncEngine(local: files, identity: identity())
        let result = try await reopened.exchange(in: folder, readsOthers: false)
        XCTAssertFalse(result.tookNewIdentity)
        XCTAssertEqual(drive.copiedNames, copied, "nothing is sent again")
        let kept = try await SyncEngine(local: files, identity: identity()).keptBookIDs()
        XCTAssertEqual(kept, [book])
    }

    /// The files this device sent are gone from the folder, as after a person emptied it. A device that joins then waits for
    /// nothing, and holds every choice.
    func testAnEmptiedFolderGetsASnapshot() async throws {
        let sandbox = try makeSandboxDirectory("sync-emptied-folder")
        let (_, folder) = makeDrive(sandbox)
        let mac = try SyncEngine(local: local(sandbox, "mac"), identity: identity())
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)
        let own = folder.deviceFolder(await mac.deviceID)
        try FileManager.default.removeItem(at: own)
        _ = try await mac.exchange(in: folder)
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "p"))
        let received = try await phone.exchange(in: folder)
        XCTAssertTrue(received.read.notArrived.isEmpty)
        let kept = await phone.keptBookIDs()
        XCTAssertEqual(kept, [book])
    }

    /// TextMouth stops, or the disk is full, half way through a change of identity. The next start makes the change anew: with
    /// the clock of the old ID this device's backups would be refused for good.
    func testAChangeOfIdentityStoppedHalfWayIsMadeAnew() async throws {
        let row = SyncTestFixtures.book()
        for name in ["outbox.json", "registers.json", "cursors.json", "baseline.json", "clock.json"] {
            let files = local(try makeSandboxDirectory("sync-half-identity"), "mac")
            let old = try SyncEngine(local: files, identity: identity())
            try await old.record(library: SyncTestFixtures.library(books: [row]))
            try files.saveCursors(SyncCursors())
            // A folder in the place of the file refuses its replacement.
            let url = files.root.appendingPathComponent(name), before = try Data(contentsOf: url)
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            XCTAssertThrowsError(try SyncEngine(local: files, identity: identity(install: "install-2")), name)
            try FileManager.default.removeItem(at: url)
            try before.write(to: url)

            let restored = try SyncEngine(local: files, identity: identity(install: "install-2"))
            let pending = await restored.pendingChanges()
            XCTAssertEqual(pending, 0, name)
            try await restored.record(library: SyncTestFixtures.library(books: [row]))
            let scan = await restored.beginBackup()
            let sent = try await restored.recordContent(SyncTestFixtures.content(of: row), for: row.id, replacing: nil, scanned: scan)
            XCTAssertTrue(sent, name)
        }
    }

    /// The clock's file is gone, or from before this device had a new ID, and another device's clock is an hour ahead. What a
    /// person chooses here after seeing that device's choice still wins, and a backup is taken.
    func testALostOrOlderClockStillDatesAChoiceAfterWhatIsKnown() async throws {
        let row = SyncTestFixtures.book()
        for older in [nil, SyncClock(device: "an-earlier-id")] {
            let sandbox = try makeSandboxDirectory("sync-older-clock")
            let (_, folder) = makeDrive(sandbox)
            let ahead = try SyncEngine(local: local(sandbox, "mac"), identity: identity(), now: { Date().addingTimeInterval(3_600) })
            let files = local(sandbox, "phone"), phoneID = identity("iPhone", install: "p")
            let phone = try SyncEngine(local: files, identity: phoneID)
            try await phone.record(library: SyncTestFixtures.library(books: [row]))
            try await ahead.recordKeep(true, for: [book])
            for engine in [ahead, phone] { _ = try await engine.exchange(in: folder) }
            if let older { try files.saveClock(older) } else { try FileManager.default.removeItem(at: files.clockURL) }

            let reopened = try SyncEngine(local: files, identity: phoneID)
            try await reopened.recordKeep(false, for: [book])
            let kept = await reopened.keptBookIDs()
            XCTAssertEqual(kept, [])
            let scan = await reopened.beginBackup()
            let sent = try await reopened.recordContent(SyncTestFixtures.content(of: row), for: row.id, replacing: nil, scanned: scan)
            XCTAssertTrue(sent)
        }
    }

    /// Only this metadata save fails. A directory at its name refuses atomic replacement while the change file
    /// can still be written. Put back the previous metadata as a failed write would leave it (B415).
    private func failKeepSave(on engine: SyncEngine, at url: URL) async throws {
        let previous = try Data(contentsOf: url)
        let manager = FileManager.default
        try manager.removeItem(at: url)
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        do {
            try await engine.recordKeep(true, for: [book])
            XCTFail("the outbox metadata write should have failed")
        } catch {
            let pending = await engine.pendingChanges()
            XCTAssertEqual(pending, 1, "the change reached the outbox before the failure")
        }
        try manager.removeItem(at: url)
        try previous.write(to: url)
    }

    /// A new reader starts at the snapshot and skips the earlier file. The same sender must include the Keep
    /// even when the index failed before the engine's usual interruption hook (B415).
    func testSnapshotIncludesKeepAfterOutboxIndexWriteFails() async throws {
        let sandbox = try makeSandboxDirectory("sync-index-write-failure")
        let (_, folder) = makeDrive(sandbox)
        let files = local(sandbox, "mac")
        let mac = try SyncEngine(local: files, identity: identity())
        try await failKeepSave(on: mac, at: files.outboxIndexURL)
        XCTAssertEqual(files.loadDevice()?.lastSeq, 1)
        let change = files.outboxFolder.appendingPathComponent(SyncNames.changeFile(seq: 1, kind: .changes))
        let entry = try XCTUnwrap(files.read(SyncChangeFile.self, at: change)?.entries.first)
        XCTAssertEqual(entry.key, .book(book, .keep))
        XCTAssertEqual(entry.value, .bool(true))

        _ = try await mac.exchange(in: folder)
        XCTAssertEqual(files.loadDevice()?.lastSnapshotSeq, 2)
        let phone = try SyncEngine(local: local(sandbox, "phone"), identity: identity("iPhone", install: "p"))
        let received = try await phone.exchange(in: folder)
        XCTAssertEqual(received.read.entries, [entry])
        let kept = await phone.keptBookIDs()
        XCTAssertEqual(kept, [book])
    }

    /// A copy can retry the metadata without a new snapshot. The saved sequence must catch up with the
    /// index before a restart can reuse the number of the change that just went out (B415).
    func testCopyAfterDeviceWriteFailsPreservesKeepAndSequence() async throws {
        let sandbox = try makeSandboxDirectory("sync-device-write-failure")
        let (_, folder) = makeDrive(sandbox)
        let files = local(sandbox, "mac")
        let mac = try SyncEngine(local: files, identity: identity())
        _ = try await mac.exchange(in: folder)
        try await failKeepSave(on: mac, at: files.deviceURL)
        XCTAssertEqual(files.loadDevice()?.lastSeq, 1)
        let kept = await mac.keptBookIDs()
        XCTAssertEqual(kept, [book])

        _ = try await mac.exchange(in: folder)
        XCTAssertEqual(files.loadDevice()?.lastSnapshotSeq, 1)
        XCTAssertEqual(files.loadDevice()?.lastSeq, 2)
        XCTAssertEqual(files.loadRegisters().entries[.book(book, .keep)]?.value, .bool(true))
        let restarted = try SyncEngine(local: files, identity: identity())
        try await restarted.recordKeep(false, for: [book])
        XCTAssertEqual(files.loadDevice()?.lastSeq, 3)
    }

    /// Simulate a copy made before B415. The first snapshot's device file survived a write failure,
    /// while the index and the shared folder both recorded the next Keep at sequence two (B487).
    private func olderDeviceFile() async throws -> (files: SyncLocalFiles, folder: SyncFolder, old: SyncDeviceState, shared: URL) {
        let sandbox = try makeSandboxDirectory("sync-older-device")
        let (_, folder) = makeDrive(sandbox)
        let files = local(sandbox, "mac")
        let mac = try SyncEngine(local: files, identity: identity())
        _ = try await mac.exchange(in: folder)
        let old = try XCTUnwrap(files.loadDevice())
        XCTAssertEqual(old.lastSeq, 1)
        try await mac.recordKeep(true, for: [book])
        _ = try await mac.exchange(in: folder)
        let shared = folder.deviceFolder(old.deviceID).appendingPathComponent(SyncNames.changeFile(seq: 2, kind: .changes))
        let index = try XCTUnwrap(files.read(SyncOutboxIndex.self, at: files.outboxIndexURL))
        XCTAssertEqual(index.items.first { $0.seq == 2 }?.state, .uploaded)
        try files.saveDevice(old)
        return (files, folder, old, shared)
    }

    /// Repair the sequence before recording, even if the device has yet to reach the cloud. The
    /// new Keep must travel under the same ID without replacing either copy of the old one (B487).
    func testOlderDeviceFileCannotReuseAnIndexedSequence() async throws {
        let (files, folder, old, shared) = try await olderDeviceFile()
        let original = try Data(contentsOf: shared)
        let mac = try SyncEngine(local: files, identity: identity())
        XCTAssertEqual(files.loadDevice()?.lastSeq, 2)
        try await mac.recordKeep(false, for: [book])
        XCTAssertEqual(files.loadDevice()?.lastSeq, 3)
        XCTAssertEqual(try Data(contentsOf: files.outboxFolder.appendingPathComponent(shared.lastPathComponent)), original)
        let result = try await mac.exchange(in: folder)
        XCTAssertFalse(result.tookNewIdentity)
        XCTAssertEqual(files.loadDevice()?.deviceID, old.deviceID)
        XCTAssertEqual(try Data(contentsOf: shared), original)

        let phoneFiles = local(files.root.deletingLastPathComponent(), "phone")
        let phone = try SyncEngine(local: phoneFiles, identity: identity("iPhone", install: "p"))
        _ = try await phone.exchange(in: folder)
        let received = await phone.entry(for: .book(book, .keep))
        XCTAssertEqual(received?.value, .bool(false))
        XCTAssertEqual(received?.stamp.device, old.deviceID)
    }

    /// Add a pending change to the restored copy before it learns of the conflict. Advertising its
    /// sequence under the original ID would leave every reader waiting for a file that never comes (B496).
    private func checkConflictingPublication(
        _ mac: SyncEngine, files: SyncLocalFiles, folder: SyncFolder, keptByOriginal: UUID, retryAfterBusy: Bool = false
    ) async throws {
        let originalID = await mac.deviceID
        let originalFolder = folder.deviceFolder(originalID)
        let device = originalFolder.appendingPathComponent(SyncNames.deviceFile)
        let before = try Data(contentsOf: device)
        XCTAssertEqual(try SyncFormats.decodeDeviceFile(before).lastSeq, 2)
        try await mac.recordKeep(false, for: [book])
        XCTAssertEqual(files.loadDevice()?.lastSeq, 3)

        // A conflict first visible to the copy plan is identified on the next exchange. Even
        // between the two runs no reader may be told to wait for the unsent change (B499).
        if retryAfterBusy {
            do {
                _ = try await mac.exchange(in: folder, readsOthers: false)
                XCTFail("the changed listing should have stopped copying")
            } catch SyncProblem.folderBusy {}
            XCTAssertEqual(files.loadDevice()?.deviceID, originalID)
            XCTAssertEqual(try Data(contentsOf: device), before)
            let pending = await mac.pendingChanges()
            XCTAssertGreaterThan(pending, 0)
        }

        let result = try await mac.exchange(in: folder, readsOthers: false)
        XCTAssertTrue(result.tookNewIdentity)
        let replacementID = await mac.deviceID
        XCTAssertNotEqual(replacementID, originalID)
        XCTAssertEqual(try Data(contentsOf: device), before)
        let sent = try folder.access.list(originalFolder).map(\.name)
        XCTAssertFalse(sent.contains(SyncNames.changeFile(seq: 3, kind: .changes)))

        // The restored copy under its new ID and a third device both see the original writer's
        // choice. Neither this run nor the third device's next one waits for sequence three.
        let reading = try await mac.exchange(in: folder)
        XCTAssertTrue(reading.read.notArrived.isEmpty)
        XCTAssertEqual(reading.read.cursors.merged[originalID], 2)
        let onMac = await mac.keptBookIDs()
        XCTAssertEqual(onMac, [keptByOriginal])
        let thirdFiles = local(files.root.deletingLastPathComponent(), "third")
        let third = try SyncEngine(local: thirdFiles, identity: identity("iPhone", install: "third"))
        let received = try await third.exchange(in: folder)
        XCTAssertTrue(received.read.notArrived.isEmpty)
        XCTAssertEqual(received.read.cursors.merged[originalID], 2)
        XCTAssertEqual(received.read.cursors.merged[replacementID], 1)
        let onThird = await third.keptBookIDs()
        XCTAssertEqual(onThird, onMac)
        let next = try await third.exchange(in: folder)
        XCTAssertTrue(next.read.notArrived.isEmpty)
        XCTAssertTrue(next.read.entries.isEmpty)
    }

    /// The uploaded flag of a recovered sequence cannot vouch for a different file of the same
    /// incarnation on the drive. The comparison must survive a restart after repair (B487).
    func testRecoveredSequenceWithDifferentSharedBytesTakesANewIdentity() async throws {
        let (files, folder, old, shared) = try await olderDeviceFile()
        var conflict = try SyncFormats.decodeChangeFile(Data(contentsOf: shared), named: shared.lastPathComponent)
        let otherBook = UUID()
        conflict.entries = [SyncTestFixtures.entry(.book(otherBook, .keep), .bool(true), wall: 1, device: old.deviceID)]
        let theirs = try SyncFormats.encode(conflict)
        try folder.access.write(theirs, to: shared, replacing: true)
        _ = try SyncEngine(local: files, identity: identity())
        let mac = try SyncEngine(local: files, identity: identity())
        try await checkConflictingPublication(mac, files: files, folder: folder, keptByOriginal: otherBook)
        XCTAssertEqual(try Data(contentsOf: shared), theirs)
    }

    /// A different writer can use the recovered number for a snapshot instead. Publishing a change
    /// of that number beside the snapshot would leave peers with two choices for one sequence (B487).
    func testRecoveredChangeConflictsWithSharedSnapshotOfSameNumber() async throws {
        try await checkConflictingSnapshot(arriving: .beforeRead)
    }

    /// The second snapshot first appears while verification is reading the first one (B498).
    func testSnapshotArrivingDuringVerificationConflictsBeforePublication() async throws {
        try await checkConflictingSnapshot(arriving: .duringRead)
    }

    /// The second snapshot arrives at the listing that decides what to copy. The old device's
    /// sequence must stay at two through the refusal, the retry and a third reader's next run (B499).
    func testSnapshotArrivingAtCopyPlanningLeavesTheOriginalSequenceAlone() async throws {
        try await checkConflictingSnapshot(arriving: .atCopyPlan)
    }

    /// When the simulated drive makes the other writer's snapshot visible.
    private enum SnapshotArrival: Sendable { case beforeRead, duringRead, atCopyPlan }

    /// All arrival times must protect the writer's device record and prevent a competing
    /// changes file of the same sequence.
    private func checkConflictingSnapshot(arriving: SnapshotArrival) async throws {
        let (files, folder, old, shared) = try await olderDeviceFile()
        var snapshot = try SyncFormats.decodeChangeFile(Data(contentsOf: shared), named: shared.lastPathComponent)
        snapshot.kind = .snapshot
        let name = SyncNames.changeFile(seq: snapshot.seq, kind: .snapshot)
        let url = folder.deviceFolder(old.deviceID).appendingPathComponent(name)
        try FileManager.default.removeItem(at: shared)
        let theirs = try SyncFormats.encode(snapshot)
        if arriving == .beforeRead {
            try folder.access.write(theirs, to: url, replacing: false)
        } else {
            let drive = try XCTUnwrap(folder.access as? SyncTestDrive)
            let deliver: @Sendable () -> Void = {
                do {
                    try drive.write(theirs, to: url, replacing: false)
                } catch {
                    XCTFail("Could not deliver the second snapshot: \(error)")
                }
            }
            drive.atNextRead(of: SyncNames.changeFile(seq: 1, kind: .snapshot)) {
                if arriving == .duringRead {
                    deliver()
                } else {
                    // The first listing finishes verification. Make the file visible to the
                    // following listing, when the engine is about to copy the pending changes.
                    drive.atNextListing(of: old.deviceID) {
                        drive.atNextListing(of: old.deviceID, deliver)
                    }
                }
            }
        }
        let mac = try SyncEngine(local: files, identity: identity())
        try await checkConflictingPublication(
            mac, files: files, folder: folder, keptByOriginal: book, retryAfterBusy: arriving == .atCopyPlan
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.path))
        XCTAssertEqual(try Data(contentsOf: url), theirs)
    }

    /// An unreadable copy is neither proof of another writer nor permission to publish the next
    /// sequence. When verification succeeds later the original writer can send its pending Keep (B496).
    func testUnverifiedSequenceHoldsPublicationUntilItCanBeCompared() async throws {
        let (files, folder, old, shared) = try await olderDeviceFile()
        let drive = try XCTUnwrap(folder.access as? SyncTestDrive)
        let device = folder.deviceFolder(old.deviceID).appendingPathComponent(SyncNames.deviceFile)
        let before = try Data(contentsOf: device)
        let mac = try SyncEngine(local: files, identity: identity())
        try await mac.recordKeep(false, for: [book])
        drive.setBusy(shared.lastPathComponent)
        do {
            _ = try await mac.exchange(in: folder)
            XCTFail("the busy copy could not be verified")
        } catch SyncProblem.folderBusy {}
        XCTAssertEqual(try Data(contentsOf: device), before)
        let pending = SyncNames.changeFile(seq: 3, kind: .changes)
        XCTAssertFalse(try drive.list(folder.deviceFolder(old.deviceID)).map(\.name).contains(pending))

        drive.setBusy(shared.lastPathComponent, false)
        let retried = try await mac.exchange(in: folder)
        XCTAssertFalse(retried.tookNewIdentity)
        XCTAssertEqual(retried.pendingChanges, 0)
        XCTAssertEqual(try SyncFormats.decodeDeviceFile(Data(contentsOf: device)).lastSeq, 3)
        XCTAssertTrue(try drive.list(folder.deviceFolder(old.deviceID)).map(\.name).contains(pending))
    }

    /// A device ID alone cannot establish ownership of a restored outbox. Another incarnation
    /// must keep its own files and cannot supply this install's next sequence (B487).
    func testRecoveredSequenceFromAnotherIncarnationIsSetAside() async throws {
        let (files, _, old, shared) = try await olderDeviceFile()
        var other = old
        other.incarnation = UUID()
        try files.saveDevice(other)
        let mac = try SyncEngine(local: files, identity: identity())
        XCTAssertNotEqual(files.loadDevice()?.deviceID, old.deviceID)
        XCTAssertEqual(files.loadDevice()?.lastSeq, 0)
        let kept = await mac.keptBookIDs()
        XCTAssertTrue(kept.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: files.root.path)
        let name = try XCTUnwrap(names.first { $0.hasPrefix("Outbox." + old.deviceID + ".") })
        let saved = files.root.appendingPathComponent(name).appendingPathComponent(shared.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: shared))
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
