import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A synced book whose whole package is gone gets its placeholder again (B173), and no other book does. A placeholder
/// made at the wrong moment would make a second book at the next launch, or bring back one that was just deleted, so
/// most of these tests are about what stays as it is.
///
/// Every test has a data directory of its own. The two halves of a pass run by hand where something has to happen
/// between them: `LostPackages.stage`, off the main actor in the app, and `putBackLostPackages` on it.
@MainActor
final class LostPackageTests: XCTestCase {

    // MARK: - The World

    /// A library with sync on, and what the sync folder holds of its books.
    @MainActor
    private final class World {
        let model = LibraryViewModel(initializeServices: false)
        let root: URL
        let libraryDirectory: URL
        let staging: URL
        let storeID = UUID()
        let kept = KeptBooks(file: nil)
        let freed: BooksFreedOnPurpose
        var contents: [UUID: SyncContent] = [:]

        init(root: URL, preferences: UserDefaults) {
            self.root = root
            libraryDirectory = TextMouthPaths.libraryDir
            staging = root.appendingPathComponent("Sync/Staging", isDirectory: true)
            let freed = BooksFreedOnPurpose(store: preferences)
            self.freed = freed
            model.cloudCommands = LibraryCloudCommands(kept: kept, freedOnPurpose: { freed })
            model.textRereads = TextRereads()
            model.recentlyDeleted = nil
        }

        /// Adds a book that was read here, its text edited too, and that the sync folder holds. Its whole package is on
        /// disk, unless it is `lost`.
        func addBook(_ title: String, in folder: String = "", lost: Bool = false) throws -> Book {
            var book = Book(
                id: UUID(), title: title, author: "Test Fixture", format: .markdown, filePath: "", md5Hash: "lost-\(title)",
                folderPath: folder, dateAdded: Date(timeIntervalSince1970: 1_790_000_000), tmbDirectoryName: "\(title).tmb"
            )
            book.filePath = package(of: book).appendingPathComponent("Pilot Notes.md").path
            book.readingPosition = ReadingPosition(characterOffset: 120, globalCharacterOffset: 120)
            book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 28, label: "Harbour lights")]
            book.localWPM = 275
            book.epubISBN = "9780000000002"
            let file = FileFingerprint(stamp: FileStamp(byteCount: 9, modificationTimeNanoseconds: 1), digest: "a file")
            book.contentAnalysisFields = Book.ContentAnalysisFields(
                totalWordCount: 900, totalCharacterCount: 5_000, audioDuration: nil, contentIndexVersion: "1",
                cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
                textCacheFingerprint: TextCacheFingerprint(source: file, cache: file),
                editedText: EditedText(cacheDigest: "an edit", takenAt: Date(timeIntervalSince1970: 1_795_000_000)),
                pageReaderVersion: "1"
            )
            contents[book.id] = SyncTestFixtures.content(of: book)
            model.library.books.append(book)
            if !lost { try writePackage(of: book) }
            return book
        }

        /// Writes the whole package of `book`, as a device that has the book holds it.
        func writePackage(of book: Book) throws {
            let package = package(of: book), text = Data("# Pilot Notes".utf8)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try text.write(to: book.bookFileURL)
            try text.write(to: MarkdownCacheService.cacheURL(for: book))
            try book.saveBookInfoThrowing(inPackageAt: package)
            let file = StorePointer.File(
                path: book.bookFileURL.lastPathComponent, sha256: try FileDigest.sha256(of: book.bookFileURL),
                size: Int64(text.count), modified: StoreFetch.modified(book.bookFileURL), onThisDevice: true
            )
            try StoreFetch.write(StorePointer(
                formatVersion: SyncFormats.currentVersion, storeID: storeID, bookID: book.id, manifest: "m1", uploaded: "m1", files: [file]
            ), in: package)
        }

        /// Where the package of `book` belongs.
        func package(of book: Book) -> URL { SyncPlaceholder.packageDirectory(of: book, in: libraryDirectory) }

        /// Has every row name its file where another folder of the app was, as the rows of a restored iPhone do.
        func nameFilesInAnEarlierFolder() {
            for index in model.library.books.indices {
                let path = model.library.books[index].filePath
                model.library.books[index].filePath = path.replacingOccurrences(of: root.path, with: "/Users/reader/An Earlier Folder")
            }
        }

        /// Deletes the package of `book`, as Finder does, or as a restored iPhone comes without it.
        func lose(_ book: Book) throws { try FileManager.default.removeItem(at: package(of: book)) }

        /// What lies at `item`, hidden files included: each file's bytes by its path there; nil for nothing.
        func files(at item: URL) -> [String: Data]? {
            guard FileManager.default.fileExists(atPath: item.path) else { return nil }
            let paths = (try? FileManager.default.subpathsOfDirectory(atPath: item.path)) ?? []
            return Dictionary(uniqueKeysWithValues: paths.map {
                ($0, (try? Data(contentsOf: item.appendingPathComponent($0))) ?? Data())
            })
        }

        /// Whether `book` has a placeholder at its place: the record and the pointer, and nothing else.
        func hasPlaceholder(_ book: Book) -> Bool {
            files(at: package(of: book)).map { Set($0.keys) } == [StorePointer.fileName, TextMouthPaths.bookInfoFileName]
        }

        /// One pass, as a sync runs it.
        func pass(deletedInFinder: Bool = false) async {
            await model.returnLostPackages(of: contents, storeID: storeID, staging: staging, deletedInFinder: deletedInFinder)
        }

        /// The first half of a pass alone.
        func stage() -> [ReturningPackage] {
            LostPackages.stage(
                model.library.books, contents: contents, storeID: storeID, libraryDirectory: libraryDirectory,
                staging: staging, removals: model.recentlyDeleted?.store
            )
        }

        /// The second half of a pass alone.
        func putBack(_ packages: [ReturningPackage]) {
            model.putBackLostPackages(packages, in: libraryDirectory, deletedInFinder: false)
        }

        /// The books as the next launch has them, once it has followed the packages it finds elsewhere and taken in those
        /// that no row lists. A wrongly made placeholder is a second book here, or a deleted one come back.
        func booksAtTheNextLaunch() -> [Book] {
            var library = model.library
            FileImportService.adoptOrphanedTMBPackages(library: &library, libraryDirectory: libraryDirectory)
            return library.books
        }
    }

    /// A world whose data directory is the current one, and in which sync is on, until the test ends.
    private func makeWorld() throws -> World {
        let root = try makeCurrentDataDirectory("lost-packages")
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        addTeardownBlock { SyncActivity.set(wasOn) }
        return World(root: root, preferences: makeSandboxedPreferences("lost-packages"))
    }

    /// Checks that a pass leaves `book` lost while `reason` holds, and gives it its placeholder once `end` has ended it:
    /// so it was that reason, and no other, that kept it.
    private func assertWaits(
        _ book: Book, in world: World, while reason: String, end: () throws -> Void, line: UInt = #line
    ) async rethrows {
        let row = world.model.bookByID(book.id)
        await world.pass()
        XCTAssertFalse(world.hasPlaceholder(book), "\(reason): the book got a placeholder", line: line)
        XCTAssertEqual(world.model.bookByID(book.id), row, "\(reason): the row changed", line: line)
        try end()
        await world.pass()
        XCTAssertTrue(world.hasPlaceholder(book), "after \(reason): the book is still lost", line: line)
    }

    // MARK: - A Lost Book

    /// A lost book gets the record and the pointer, says In Cloud, and keeps its place, its bookmarks, and its settings.
    /// Row and record say that nothing was read here, on disk too, and a reader that has it open hears of it. The book
    /// beside it stays, and the next launch finds just the two.
    func testALostBookIsInTheCloudAgainAndKeepsItsPlace() async throws {
        let world = try makeWorld()
        let book = try world.addBook("Tidewrack Chronicle", in: "Travel/Coast"), whole = try world.addBook("Saltmarsh Almanac")
        try world.lose(book)
        var cameBack: [UUID] = []
        world.model.bookUpdates.watch(book)
        let readers = world.model.bookUpdates.events(for: book.id).sink { if case .packageCameBack(let id) = $0 { cameBack.append(id) } }
        defer { readers.cancel() }

        await world.pass()
        XCTAssertEqual(cameBack, [book.id])

        let package = world.package(of: book)
        XCTAssertTrue(world.hasPlaceholder(book), "\(world.files(at: package).map { Array($0.keys) } ?? [])")
        XCTAssertTrue(SyncPlaceholder.filesAreAway(package))
        let pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        XCTAssertEqual(pointer.storeID, world.storeID)
        XCTAssertEqual(pointer.bookID, book.id)
        XCTAssertEqual(pointer.manifest, "m1")
        XCTAssertEqual(BookCloudStates.shared.state(of: book.id), .inCloud)

        var expected = book
        expected.contentAnalysisFields = Book.ContentAnalysisFields(
            totalWordCount: 1_000, totalCharacterCount: 5_000, audioDuration: nil, contentIndexVersion: nil, cacheFormatVersion: nil
        )
        let row = try XCTUnwrap(world.model.bookByID(book.id))
        XCTAssertEqual(row, expected)
        XCTAssertTrue(EditedTextTravel.hasNoReadingHere(row, access: .live), "the record still holds the reading that is gone")
        XCTAssertEqual(LibraryPersistenceService.load().library?.books.map(\.recordsNoReadingHere), [true, false], "not saved yet")
        let record = try BookInfo.load(from: package)
        XCTAssertEqual(record.metadata.bookID, book.id)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 120)
        XCTAssertEqual(record.bookmarks.map(\.label), ["Harbour lights"])

        XCTAssertEqual(world.model.bookByID(whole.id), whole)
        XCTAssertEqual(world.booksAtTheNextLaunch().map(\.id), [book.id, whole.id])
    }

    /// A restored iPhone keeps the app's folder elsewhere than its rows say. The returned book's row names its file in
    /// today's package, or the iPhone would refuse to delete the book, taking it for a damaged one.
    func testARestoredBookNamesItsFileInTodaysFolder() async throws {
        let world = try makeWorld()
        let book = try world.addBook("Tidewrack Chronicle", in: "Travel", lost: true)
        world.nameFilesInAnEarlierFolder()

        await world.pass()

        let row = try XCTUnwrap(world.model.bookByID(book.id))
        XCTAssertEqual(row.filePath, book.filePath)
        XCTAssertNoThrow(try RecentlyDeleted(root: world.root).put(row, folderID: nil, retention: .month))
    }

    /// The books whose packages a restored iPhone does have follow the app's folder at launch: one that was imported there,
    /// and one that isn't downloaded. Otherwise the first couldn't be played, were it an audiobook, and neither be deleted.
    /// All rows change together: each change of the library compares every book.
    func testTheOtherBooksOfARestoredPhoneNameTheirFilesInTodaysFolder() async throws {
        let world = try makeWorld()
        _ = try world.addBook("Imported", in: "Travel")
        let away = try world.addBook("Not Downloaded", lost: true)
        await world.pass()
        XCTAssertTrue(world.hasPlaceholder(away))
        let paths = world.model.library.books.map(\.filePath)
        world.nameFilesInAnEarlierFolder()
        XCTAssertNotEqual(world.model.library.books.map(\.filePath), paths)
        var following: [Int] = []
        let changes = world.model.$library.map { $0.books.count(where: { paths.contains($0.filePath) }) }
            .removeDuplicates().sink { following.append($0) }
        defer { changes.cancel() }

        world.model.migrateOldBooksIfNeeded()

        XCTAssertEqual(world.model.library.books.map(\.filePath), paths)
        XCTAssertEqual(following, [0, 2], "the rows changed one by one")
        for book in world.model.library.books {
            XCTAssertNoThrow(try FileImportService.managedPackageURLForDeletion(book), book.title)
        }
    }

    /// The books of a restored iPhone come back together, 500 at a time: as one change of the library and one of the states
    /// its rows show, with two files for each, nothing said, and nothing left in the staging folder. Between two such steps
    /// the main thread is free for VoiceOver. The next sync finds nothing to do.
    func testHundredsOfLostBooksAreOneChange() async throws {
        let world = try makeWorld(), count = LostPackages.atOnce + 1
        for number in 1...count { _ = try world.addBook("Volume \(number)", in: number.isMultiple(of: 2) ? "Travel" : "", lost: true) }
        let books = world.model.library.books
        var changes = 0, changesAtNextTurn: [Int] = [], inCloud: [Int] = []
        let subscriptions = [
            world.model.$library.dropFirst().sink { _ in
                changes += 1
                Task { changesAtNextTurn.append(changes) }
            },
            BookCloudStates.shared.$states.map { states in books.count(where: { states[$0.id] == .inCloud }) }
                .removeDuplicates().sink { inCloud.append($0) }
        ]
        defer { subscriptions.forEach { $0.cancel() } }
        let said = VoiceOverAnnouncer.recordedAnnouncements.count

        await world.pass()

        XCTAssertEqual(books.filter { !world.hasPlaceholder($0) }.map(\.title), [])
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(changesAtNextTurn.first, 1, "nothing else had a turn between the two steps")
        XCTAssertEqual(inCloud, [0, LostPackages.atOnce, count])
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.dropFirst(said).map(\.message), [])
        XCTAssertEqual(world.files(at: world.staging), [:], "the staging folder was not emptied")

        await world.pass()
        XCTAssertEqual(changes, 2, "the second pass changed the library again")
    }

    /// After a deletion in Finder a book stays in the cloud, whatever this device downloads by itself, as after Remove
    /// Download, unless it is a kept book, which Remove Download refuses too. A book that a restore lost comes back as
    /// any other.
    func testOnlyABookDeletedInFinderStaysInTheCloud() async throws {
        let world = try makeWorld()
        let deleted = try world.addBook("Deleted In Finder", lost: true), kept = try world.addBook("Kept", lost: true)
        world.kept.setSyncedBooks([kept.id])
        await world.pass(deletedInFinder: true)
        let restored = try world.addBook("Lost To A Restore", lost: true)
        await world.pass()

        for book in [deleted, kept, restored] { XCTAssertTrue(world.hasPlaceholder(book), book.title) }
        XCTAssertEqual(world.model.library.books.filter(world.freed.isHeld).map(\.title), [deleted.title])
    }

    /// What is left of a package may be an empty folder, as after a restore, one with the book's record alone, as after a
    /// lost book was recovered from Recently Deleted, or one with the file of Finder's own, as after everything in the
    /// package was deleted there. The placeholder takes its place. A link is never followed.
    func testAnEmptyFolderOrALoneRecordGivesWay() async throws {
        let world = try makeWorld()
        let empty = try world.addBook("Empty", lost: true), recorded = try world.addBook("Record Alone", lost: true)
        let emptied = try world.addBook("Emptied in Finder", lost: true), linked = try world.addBook("Linked", lost: true)
        for book in [empty, recorded, emptied] {
            try FileManager.default.createDirectory(at: world.package(of: book), withIntermediateDirectories: true)
        }
        try recorded.saveBookInfoThrowing(inPackageAt: world.package(of: recorded))
        try Data("view".utf8).write(to: world.package(of: emptied).appendingPathComponent(".DS_Store"))
        let elsewhere = try makeSandboxDirectory("lost-packages-elsewhere")
        try linked.saveBookInfoThrowing(inPackageAt: elsewhere)
        try FileManager.default.createSymbolicLink(at: world.package(of: linked), withDestinationURL: elsewhere)

        await world.pass()

        for book in [empty, recorded, emptied] { XCTAssertTrue(world.hasPlaceholder(book), book.title) }
        XCTAssertEqual(world.files(at: elsewhere).map { Array($0.keys) }, [TextMouthPaths.bookInfoFileName])
        XCTAssertEqual(world.model.bookByID(linked.id), linked)
    }

    /// A Library folder that is a link to another disk works as any other.
    func testALinkedLibraryFolderIsLookedThrough() async throws {
        let world = try makeWorld()
        let elsewhere = try makeSandboxDirectory("lost-packages-disk").appendingPathComponent("Books", isDirectory: true)
        try FileManager.default.moveItem(at: world.libraryDirectory, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: world.libraryDirectory, withDestinationURL: elsewhere)
        let lost = try world.addBook("Lost", lost: true), moved = try world.addBook("Moved In Finder")
        try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Shelf"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(
            at: world.package(of: moved), to: elsewhere.appendingPathComponent("Shelf/\(moved.tmbDirectoryName)")
        )

        await world.pass()

        XCTAssertTrue(world.hasPlaceholder(lost))
        XCTAssertNil(world.files(at: world.package(of: moved)), "the moved package was not found through the link")
    }

    // MARK: - What Is Left Alone

    /// A package that is there is never touched, whatever it holds: whole, without its pointer, a placeholder, or with a
    /// single file beside the record.
    func testAPackageThatIsThereStaysAsItIs() async throws {
        let world = try makeWorld()
        let whole = try world.addBook("Whole"), noPointer = try world.addBook("No Pointer"), away = try world.addBook("Away")
        let textAlone = try world.addBook("Text Alone")
        try FileManager.default.removeItem(at: world.package(of: noPointer).appendingPathComponent(StorePointer.fileName))
        for name in [StorePointer.fileName, away.bookFileURL.lastPathComponent] {
            try FileManager.default.removeItem(at: world.package(of: textAlone).appendingPathComponent(name))
        }
        try world.lose(away)
        await world.pass()
        let library = world.model.library, files = world.files(at: world.libraryDirectory)

        await world.pass()

        XCTAssertEqual(world.model.library, library)
        XCTAssertEqual(world.files(at: world.libraryDirectory), files)
        XCTAssertEqual(world.model.library.books.filter { world.hasPlaceholder($0) }.map(\.title), ["Away"])
        XCTAssertEqual(world.model.bookByID(whole.id), whole)
    }

    /// No placeholder is made for a book that the sync folder can't bring back: one never backed up or removed on another
    /// device, a feed's item, one that its web address brings, or a row whose package has no name of the library's.
    func testABookThatTheSyncFolderDoesNotHoldStaysAsItIs() async throws {
        let world = try makeWorld()
        let unknown = try world.addBook("No Content", lost: true)
        world.contents[unknown.id] = nil
        for title in ["Feed Item", "Reloaded", "Awaited", "Bad Name", "Bad Folder"] { _ = try world.addBook(title, lost: true) }
        var scheduled = WebSource(address: try XCTUnwrap(URL(string: "https://example.org/tides"))), awaited = scheduled
        scheduled.reloadHours = 24
        awaited.awaitsFirstLoad = true
        world.model.library.books[1].feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:tides")
        world.model.library.books[2].webSource = scheduled
        world.model.library.books[3].webSource = awaited
        world.model.library.books[4].tmbDirectoryName = "../Outside.tmb"
        world.model.library.books[5].folderPath = "../Outside"
        let library = world.model.library

        await world.pass()

        XCTAssertEqual(world.model.library, library)
        XCTAssertEqual(world.files(at: world.libraryDirectory), [:])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: world.root.path).filter { $0.contains("Outside") }, [])
    }

    /// While the library's folder is away, or part of it can't be read, nothing is made: what is missing may be there. Nor
    /// is the Library folder itself made, in which the books would seem to have been deleted.
    func testNothingIsMadeWhileTheLibraryCannotBeSeen() async throws {
        let world = try makeWorld()
        let files = FileManager.default, library = world.libraryDirectory
        let first = try world.addBook("First", lost: true)
        try files.removeItem(at: library)
        try await assertWaits(first, in: world, while: "the Library folder is missing") {
            XCTAssertNil(world.files(at: library), "the Library folder was made")
            try files.createDirectory(at: library, withIntermediateDirectories: true)
        }

        let second = try world.addBook("Second", lost: true)
        let aside = world.root.appendingPathComponent("Aside", isDirectory: true)
        try files.moveItem(at: library, to: aside)
        try files.createSymbolicLink(at: library, withDestinationURL: world.root.appendingPathComponent("Disk Away"))
        try await assertWaits(second, in: world, while: "the Library folder's disk is away") {
            try files.removeItem(at: library)
            try files.moveItem(at: aside, to: library)
        }

        let third = try world.addBook("Third", lost: true)
        let locked = library.appendingPathComponent("Locked", isDirectory: true)
        try files.createDirectory(at: locked, withIntermediateDirectories: true)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        try await assertWaits(third, in: world, while: "a folder of the library can't be read") {
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        }

        let fourth = try world.addBook("Fourth", lost: true)
        let staged = world.stage()
        try files.moveItem(at: library, to: aside)
        world.putBack(staged)
        XCTAssertNil(world.files(at: library), "the Library folder was made as it went away")
        try files.moveItem(at: aside, to: library)
        XCTAssertEqual(world.model.bookByID(fourth.id), fourth)
    }

    /// When a placeholder can't be made, as on a full disk, those made before it go again: none of the books gets one now,
    /// and the next sync would make them all once more beside what was left.
    func testAPlaceholderThatCannotBeMadeLeavesNoneBehind() throws {
        let world = try makeWorld()
        _ = try world.addBook("Made", lost: true)
        let fails = try world.addBook("Not Made", lost: true)
        try FileManager.default.createDirectory(at: world.staging, withIntermediateDirectories: true)
        try Data().write(to: world.staging.appendingPathComponent(fails.id.uuidString))

        XCTAssertEqual(world.stage().count, 0)

        XCTAssertNil(world.files(at: world.staging))
    }

    // MARK: - The Moment

    /// A book whose package something is writing, moving, or replacing waits for the next sync, and gets its placeholder
    /// then.
    func testABookInUseWaits() async throws {
        let world = try makeWorld()
        let model = world.model, states = BookCloudStates.shared
        let progress = BookDownloadProgress(completedFiles: 0, totalFiles: 1, completedBytes: 0, totalBytes: 9)
        let uses: [(name: String, begin: (UUID) -> Void, end: (UUID) -> Void)] = [
            ("its package moves", { model.bookUpdates.packagesWillMove([$0]) }, { model.bookUpdates.packagesDidMove([$0]) }),
            ("its text is read again", { model.textRereads.begin($0, for: .encoding) }, { model.textRereads.end($0) }),
            ("its audio is edited", { model.audioEditActivity.beginUse(of: $0) }, { model.audioEditActivity.endUse(of: $0) }),
            ("it is transcribed", { TranscribedBooks.shared.setTranscribing($0) }, { _ in TranscribedBooks.shared.setTranscribing(nil) }),
            ("its download is removed", { model.booksBeingFreed.begin($0) }, { model.booksBeingFreed.end($0) }),
            ("its audio is converted", { model.oggConversion.begin(bookID: $0, title: "", tracks: 1) }, { model.oggConversion.end(bookID: $0) }),
            ("it downloads", { states.record(.downloading(progress), for: $0) }, { states.record(.local, for: $0) }),
        ]
        for use in uses {
            let book = try world.addBook(use.name, lost: true)
            use.begin(book.id)
            await assertWaits(book, in: world, while: use.name) { use.end(book.id) }
        }
    }

    /// Nothing is made while an operation holds the library's storage, whether it began before the pass or in the middle of
    /// it, nor while an import runs, whose package can be there before its book is listed.
    func testNothingIsMadeWhileTheStorageIsHeldOrAnImportRuns() async throws {
        let world = try makeWorld()
        let book = try world.addBook("Held", lost: true)
        let staged = world.stage()
        XCTAssertEqual(staged.map(\.book.id), [book.id])
        let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
        defer { hold.release() }
        world.putBack(staged)
        XCTAssertFalse(world.hasPlaceholder(book), "the placeholder was put in a library being moved")
        await assertWaits(book, in: world, while: "books move between folders") { hold.release() }

        let second = try world.addBook("Beside An Import", lost: true)
        let started = expectation(description: "the import started"), ended = expectation(description: "the import ended")
        let finish = makeGate()
        DispatchQueue.global().async {
            StorageBoundary.shared.perform(.importing) { _ in
                started.fulfill()
                finish.wait()
            }
            ended.fulfill()
        }
        await fulfillment(of: [started], timeout: 10)
        await world.pass()
        XCTAssertFalse(world.hasPlaceholder(second), "the placeholder was made while an import ran")
        finish.signal()
        await fulfillment(of: [ended], timeout: 10)
        await world.pass()
        XCTAssertTrue(world.hasPlaceholder(second))
    }

    /// Nothing is put back once sync is off: the pointer would name a folder that TextMouth no longer reads.
    func testNothingIsPutBackOnceSyncIsOff() throws {
        let world = try makeWorld()
        let book = try world.addBook("Late", lost: true)
        let staged = world.stage()
        SyncActivity.set(false)
        world.putBack(staged)
        XCTAssertNil(world.files(at: world.package(of: book)))
        XCTAssertEqual(world.model.bookByID(book.id), book)
    }

    /// Nothing is put back once another library is open, which may be a copy of this one with the same books.
    func testNothingIsPutBackOnceAnotherLibraryIsOpen() throws {
        let world = try makeWorld()
        let book = try world.addBook("In Both", lost: true)
        let staged = world.stage()
        _ = try makeCurrentDataDirectory("lost-packages-other")

        world.putBack(staged)

        XCTAssertEqual(world.files(at: world.libraryDirectory), [:])
        XCTAssertEqual(world.model.bookByID(book.id), book)
    }

    /// A book that the library moved to another folder meanwhile gets nothing at its old place, and one book stays one.
    func testABookMovedMeanwhileGetsNothingAtItsOldPlace() throws {
        let world = try makeWorld()
        let book = try world.addBook("Moving")
        let aside = world.root.appendingPathComponent("On Its Way", isDirectory: true)
        try FileManager.default.moveItem(at: world.package(of: book), to: aside)
        let staged = world.stage()
        XCTAssertEqual(staged.count, 1)

        var moved = book
        moved.folderPath = "Shelf"
        try FileManager.default.createDirectory(at: world.libraryDirectory.appendingPathComponent("Shelf"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: aside, to: world.package(of: moved))
        world.model.library.books = [moved]
        world.putBack(staged)

        XCTAssertNil(world.files(at: world.package(of: book)))
        XCTAssertEqual(world.model.library.books, [moved])
        XCTAssertEqual(world.booksAtTheNextLaunch().map(\.folderPath), ["Shelf"])
    }

    /// A package that was moved in Finder to another folder of the library isn't lost: the next launch follows it there. A
    /// placeholder at the old place would keep it from doing so, and leave the book's files unused. Files that are named as
    /// packages are don't hide it.
    func testAPackageMovedInFinderIsFollowedAtTheNextLaunch() async throws {
        let world = try makeWorld()
        let book = try world.addBook("Moved In Finder")
        let shelf = world.libraryDirectory.appendingPathComponent("Shelf", isDirectory: true)
        for number in 1...20 { try Data().write(to: world.libraryDirectory.appendingPathComponent("Loose File \(number).tmb")) }
        try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: world.package(of: book), to: shelf.appendingPathComponent(book.tmbDirectoryName))

        await world.pass()

        XCTAssertNil(world.files(at: world.package(of: book)))
        let next = world.booksAtTheNextLaunch()
        XCTAssertEqual(next.map(\.id), [book.id])
        XCTAssertEqual(next.map(\.folderPath), ["Shelf"])
    }

    /// A package that came back meanwhile, from the Trash, say, stays as it is, and so does whatever else took its place. A
    /// book whose folder can't be written keeps its row.
    func testAPackageThatCameBackMeanwhileStays() throws {
        let world = try makeWorld()
        let returned = try world.addBook("From The Trash", lost: true), replaced = try world.addBook("Replaced", lost: true)
        let refused = try world.addBook("Refused", in: "Read Only", lost: true)
        let staged = world.stage()
        XCTAssertEqual(staged.count, 3)
        try world.writePackage(of: returned)
        try Data("a file by the package's name".utf8).write(to: world.package(of: replaced))
        let folder = world.package(of: refused).deletingLastPathComponent().path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        let files = world.files(at: world.libraryDirectory), library = world.model.library

        world.putBack(staged)

        XCTAssertEqual(world.files(at: world.libraryDirectory), files)
        XCTAssertEqual(world.model.library, library)
    }

    /// Put Back in Finder replaces a placeholder with the old package, and the book is whole again. A text edited just before
    /// the deletion, which no other device has, is still known for an edit once a place is saved: a record that forgot it
    /// would let the next reading write over the text.
    func testAPackagePutBackOverItsPlaceholderKeepsItsEditedText() async throws {
        let world = try makeWorld()
        var book = try world.addBook("From The Trash", in: "Travel")
        let package = world.package(of: book), trash = world.root.appendingPathComponent("Trash.tmb"), text = "The buoy off the point is red."
        try Data(text.utf8).write(to: MarkdownCacheService.cacheURL(for: book))
        book.editedText = EditedText(cacheDigest: FingerprintHasher.md5.digestOfData(Data(text.utf8)), takenAt: Date(timeIntervalSince1970: 1_795_000_100))
        world.model.library.books = [book]
        try book.saveBookInfoThrowing(
            contentIndex: BookContentIndex.build(fromChapters: [Chapter(title: "Pilot Notes", text: text)], format: book.format), inPackageAt: package
        )
        try FileManager.default.moveItem(at: package, to: trash)
        await world.pass(deletedInFinder: true)
        XCTAssertTrue(world.hasPlaceholder(book))

        try world.lose(book)
        try FileManager.default.moveItem(at: trash, to: package)
        world.model.library.books[0].readingPosition = ReadingPosition(characterOffset: 240, globalCharacterOffset: 240)
        let row = world.model.library.books[0]
        LibraryPersistenceService.saveBookInfo(for: row)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)

        XCTAssertTrue(BookTextEditSessions.holdsTakenEdit(row, access: .live))
        XCTAssertEqual(try BookInfo.load(from: package).state.readingPosition?.characterOffset, 240)
        XCTAssertEqual(world.booksAtTheNextLaunch(), [row])
    }

    /// A book deleted meanwhile isn't brought back, now or at the next launch.
    func testABookDeletedMeanwhileStaysDeleted() throws {
        let world = try makeWorld()
        let book = try world.addBook("Deleted", lost: true)
        let staged = world.stage()
        XCTAssertEqual(staged.count, 1)
        world.model.library.books = []

        world.putBack(staged)

        XCTAssertEqual(world.files(at: world.libraryDirectory), [:])
        XCTAssertEqual(world.booksAtTheNextLaunch(), [])
        XCTAssertNil(world.model.bookByID(book.id))
    }

    /// On the iPhone a book on its way to Recently Deleted may still be listed: it gets no placeholder, which would keep it
    /// in the library for good. A copy that has been there for a while, of a book that came back since, is no reason to
    /// leave the book lost.
    func testABookOnItsWayToRecentlyDeletedGetsNothing() async throws {
        let world = try makeWorld()
        let bin = RecentlyDeletedBooks()
        world.model.recentlyDeleted = bin
        let book = try world.addBook("Removed Here")
        let removal = try bin.store.put(book, folderID: nil, retention: .month)

        try await assertWaits(book, in: world, while: "its removal isn't saved yet") { try bin.store.commit(removal) }
    }

    /// A row that changed while its placeholder was made keeps the change, and the record takes it too.
    func testARowChangedMeanwhileIsWrittenAsItIs() throws {
        let world = try makeWorld()
        let book = try world.addBook("Before", lost: true)
        let staged = world.stage()
        world.model.library.books[0].title = "After"

        world.putBack(staged)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)

        XCTAssertEqual(world.model.bookByID(book.id)?.title, "After")
        XCTAssertEqual(try BookInfo.load(from: world.package(of: book)).metadata.title, "After")
    }

    /// A reading that ended just before the package went reaches the row up to half a second later. After the placeholder
    /// it would say again that the book was read here, and the text edited here would not come back.
    func testAReadingThatStillWaitsForItsRowGoesWithThePackage() throws {
        let world = try makeWorld()
        let book = try world.addBook("Just Read", lost: true)
        let staged = world.stage()
        world.model.analysisSummaries.add(ContentAnalysisSummary(committed: book))

        world.putBack(staged)
        world.model.analysisSummaries.flush()

        XCTAssertTrue(world.hasPlaceholder(book))
        XCTAssertEqual(world.model.bookByID(book.id)?.recordsNoReadingHere, true)
    }

    /// A backup that was under way when the package went ends after the placeholder took its place, and writes its pointer
    /// over the placeholder's. The book's own file still counts as away, so the version just backed up downloads.
    func testABackupThatEndsAfterThePackageWentLeavesTheBookInTheCloud() throws {
        let world = try makeWorld()
        let book = try world.addBook("Late Backup"), package = world.package(of: book)
        try FileManager.default.removeItem(at: package.appendingPathComponent(StorePointer.fileName))
        let drive = SyncTestDrive(root: world.root.appendingPathComponent("cloud", isDirectory: true))
        let backup = StoreBackup(folder: SyncFolder(root: drive.root, access: drive), storeID: world.storeID, staging: world.staging)
        let result = try backup.back(up: package, bookID: book.id, source: book.bookFileURL.lastPathComponent)
        try world.lose(book)
        world.putBack(world.stage())

        try backup.markUploaded(package: package, bookID: book.id, result: result)

        let pointer = try XCTUnwrap(StoreFetch.pointer(in: package))
        XCTAssertEqual(pointer.manifest, result.manifestName)
        XCTAssertEqual(pointer.files.filter { !$0.onThisDevice }.map(\.path), [book.bookFileURL.lastPathComponent])
        XCTAssertTrue(SyncPlaceholder.filesAreAway(package))
    }

    /// A backup comes to a changed book just after its package was deleted, and the placeholder returns while the backup
    /// looks into the sync folder. No version goes up: it would hold no file and be the book's newest one, and the
    /// placeholder would name it, so no download could bring the book back here.
    func testABackupThatFindsNoPackageSendsNoEmptyVersion() throws {
        let world = try makeWorld()
        let book = try world.addBook("Gone Before Its Backup"), package = world.package(of: book)
        let drive = SyncTestDrive(root: world.root.appendingPathComponent("cloud", isDirectory: true))
        let backup = StoreBackup(folder: SyncFolder(root: drive.root, access: drive), storeID: world.storeID, staging: world.staging)
        try world.lose(book)
        drive.atNextListing(of: backup.folder.bookFolder(book.id).lastPathComponent) {
            MainActor.assumeIsolated { world.putBack(world.stage()) }
        }

        XCTAssertThrowsError(try backup.back(up: package, bookID: book.id, source: book.bookFileURL.lastPathComponent)) {
            XCTAssertTrue($0 is StoreBackup.FilesAreAway, "\($0)")
        }

        XCTAssertNil(world.files(at: backup.folder.bookFolder(book.id)), "a version without files went up")
        world.putBack(world.stage())
        XCTAssertEqual(StoreFetch.pointer(in: package)?.manifest, "m1", "the placeholder names another version than the book's")
    }

    /// The row takes what the sync folder holds by now, which another device may have changed: the format, the counts, and
    /// the checksum, unless another book here has that one, since the library lists one book for each. The ISBN of the file
    /// that was here goes with it.
    func testTheRowTakesTheFilesAsTheSyncFolderHasThem() async throws {
        let world = try makeWorld()
        let changed = try world.addBook("Changed", lost: true), sameFile = try world.addBook("Same File", lost: true)
        let there = try world.addBook("There")
        for (book, checksum) in [(changed, "new-file"), (sameFile, there.md5Hash)] {
            world.contents[book.id]?.format = .epub
            world.contents[book.id]?.md5Hash = checksum
            world.contents[book.id]?.totalWordCount = 1_200
        }

        await world.pass()

        for book in [changed, sameFile] {
            let row = try XCTUnwrap(world.model.bookByID(book.id))
            XCTAssertEqual(row.format, .epub, book.title)
            XCTAssertEqual(row.totalWordCount, 1_200, book.title)
            XCTAssertNil(row.epubISBN, book.title)
        }
        XCTAssertEqual(world.model.library.books.map(\.md5Hash), ["new-file", sameFile.md5Hash, there.md5Hash])
    }

    // MARK: - The Download

    /// The whole way round: a backed up book is lost, returns as a placeholder, and downloads. Its files are those that
    /// were backed up, and the text that was edited on this device comes back with them. A record write that still waited
    /// with the old reading can't undo that: the edit would then be taken for one replaced on purpose, on every device.
    func testTheBookAndItsEditedTextComeBackWithTheDownload() async throws {
        let world = try makeWorld()
        let original = "# Pilot Notes\n\nThe buoy off the point is green.", edited = "# Pilot Notes\n\nThe buoy off the point is red."
        let book = try world.addBook("Edited", lost: true)
        let package = world.package(of: book)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(original.utf8).write(to: book.bookFileURL)
        try EditedTextTravel.write(
            EditedTextEnvelope(takenAt: Date(timeIntervalSince1970: 1_795_000_000), digest: "an edit", text: edited), in: package
        )
        let drive = SyncTestDrive(root: world.root.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let backup = try StoreBackup(folder: folder, storeID: world.storeID, staging: world.staging)
            .back(up: package, bookID: book.id, source: book.bookFileURL.lastPathComponent)
        world.contents[book.id]?.manifest = backup.manifestName
        try world.lose(book)
        LibraryPersistenceService.saveBookInfo(for: book)

        await world.pass()
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let row = try XCTUnwrap(world.model.bookByID(book.id))
        XCTAssertTrue(EditedTextTravel.hasNoReadingHere(row, access: .live), "the waiting write put the old reading back")

        let name = try await StoreFetch(folder: folder, storeID: world.storeID, staging: world.staging).fetch(package: package)
        XCTAssertFalse(SyncPlaceholder.filesAreAway(package))
        XCTAssertEqual(try String(contentsOf: book.bookFileURL, encoding: .utf8), original)
        world.model.syncDidFetch(bookID: book.id, contentPath: name)
        await world.model.textRereads.ended(book.id)
        XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8), edited)
        XCTAssertNotNil(world.model.bookByID(book.id)?.editedText)
    }
}
