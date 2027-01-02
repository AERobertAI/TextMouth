import XCTest
@testable import TextMouth

/// The library's side of syncing (FR43): how a merge's rows meet the library
/// as it is now (`SyncRowMerge`), and what `LibraryViewModel` does with a
/// merge (`applySync`). The merge itself is sync-core's; these tests hand the
/// host applications made by hand.
@MainActor
final class SyncLibraryHostTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    /// What a test made in the hosted library: packages and folders, removed after it.
    private var made: [URL] = []

    override func tearDown() async throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
    }

    /// Makes a placeholder package in the hosted library, removed after the test.
    private func makePlaceholder(_ title: String, folderPath: String = "") throws -> Book {
        var newBook = makeNewBook(title)
        newBook.book.folderPath = folderPath
        let book = try SyncPlaceholder.makePackage(for: newBook, storeID: UUID())
        made.append(book.tmbDirectory)
        return book
    }

    // MARK: - Fixtures

    /// A book with no package on disk.
    private func makeBook(_ title: String, folderPath: String = "") -> Book {
        Book(
            title: title, author: "Test Fixture", format: .txt,
            filePath: "/nonexistent/sync-host/\(UUID().uuidString).txt",
            md5Hash: "sync-host-\(UUID().uuidString)", folderPath: folderPath,
            tmbDirectoryName: "SyncHost-\(UUID().uuidString).tmb"
        )
    }

    /// An application that gives `library` as the merged one and nothing else.
    private func makeApplication(
        library: Library, add: [SyncNewBook] = [], remove: [UUID] = [], moves: Bool = false, keys: Set<SyncKey> = []
    ) -> SyncApplication {
        SyncApplication(
            library: library, booksToAdd: add, booksToRemove: remove, movesPackages: moves,
            entriesToRecord: [:], appliedKeys: keys
        )
    }

    /// A new book as sync-core's merge makes one.
    private func makeNewBook(_ title: String) -> SyncNewBook {
        let book = Book(id: UUID(), title: title, author: "Test Fixture", format: .txt, filePath: "", md5Hash: "", folderPath: "")
        let content = SyncContent(
            manifest: "m.manifest.json", format: .txt, dateAdded: Date(timeIntervalSince1970: 1_790_000_000),
            md5Hash: "new-\(UUID().uuidString)", totalWordCount: nil, audioDuration: nil
        )
        return SyncNewBook(book: book, content: content)
    }

    // MARK: - SyncRowMerge

    /// A row the merge changed replaces the library's when the library's is
    /// as it was; a row the merge left alone stays.
    func testAChangedRowReplacesTheLibrarysRow() {
        let first = makeBook("First"), second = makeBook("Second")
        let start = Library(books: [first, second])
        var merged = start
        merged.books[0].localWPM = 321
        let merge = SyncRowMerge.make(applying: makeApplication(library: merged), start: start, current: start, added: [])
        XCTAssertEqual(merge.library.books[0].localWPM, 321)
        XCTAssertEqual(merge.library.books[1], second)
        XCTAssertEqual(merge.changedBookIDs, [first.id])
        XCTAssertTrue(merge.staleBookIDs.isEmpty)
    }

    /// A row a person changed while the merge was applied is left as they
    /// made it, and its keys are not reported applied, so the next sync
    /// merges it again.
    func testARowChangedMeanwhileIsLeftAlone() {
        let book = makeBook("Busy")
        let start = Library(books: [book])
        var merged = start
        merged.books[0].localWPM = 111
        var current = start
        current.books[0].localWPM = 222
        let key = SyncKey.book(book.id, .rate)
        let application = makeApplication(library: merged, keys: [key, .book(UUID(), .title)])
        let merge = SyncRowMerge.make(applying: application, start: start, current: current, added: [])
        XCTAssertEqual(merge.library.books[0].localWPM, 222)
        XCTAssertEqual(merge.staleBookIDs, [book.id])
        XCTAssertFalse(merge.appliedKeys(of: application, failed: []).contains(key))
        XCTAssertEqual(merge.appliedKeys(of: application, failed: []).count, 1)
    }

    /// A new book joins the library, but a book whose hash the library has
    /// is refused, and its keys are not reported applied.
    func testANewBookJoinsUnlessItsHashIsKnown() {
        let existing = makeBook("Already Here")
        var duplicate = makeBook("Same File Elsewhere")
        duplicate.md5Hash = existing.md5Hash
        let fresh = makeBook("Fresh")
        let start = Library(books: [existing])
        let merge = SyncRowMerge.make(
            applying: makeApplication(library: start), start: start, current: start, added: [duplicate, fresh]
        )
        XCTAssertEqual(merge.addedBookIDs, [fresh.id])
        XCTAssertEqual(merge.refusedBookIDs, [duplicate.id])
        XCTAssertEqual(merge.library.books.count, 2)
    }

    /// Folders and the reading list follow the same rule as rows.
    func testFoldersAndTheListChangedMeanwhileAreLeftAlone() {
        let start = Library(books: [])
        var merged = start
        merged.folders = [BookFolder(name: "Merged Shelf")]
        var current = start
        current.folders = [BookFolder(name: "Own Shelf")]
        let application = makeApplication(library: merged, keys: [.folder(UUID(), .name), .readingListOption(.continuation)])
        let merge = SyncRowMerge.make(applying: application, start: start, current: current, added: [])
        XCTAssertEqual(merge.library.folders.map(\.name), ["Own Shelf"])
        XCTAssertTrue(merge.foldersAreStale)
        XCTAssertEqual(merge.appliedKeys(of: application, failed: []), [.readingListOption(.continuation)])
    }

    /// A row left alone in one field still follows the rename that moved the
    /// merged row: the folder is a field of its own (review item 5).
    func testARowChangedMeanwhileStillFollowsAFolderRename() {
        let book = makeBook("Renamed Away", folderPath: "Old")
        // The folders the rename holds, as the library the move published does.
        var start = Library(books: [book])
        start.folders = [BookFolder(name: "Old"), BookFolder(name: "New")]
        var merged = start
        merged.books[0].folderPath = "New"
        merged.books[0].localWPM = 111
        var current = start
        current.books[0].localWPM = 222
        let application = makeApplication(
            library: merged, keys: [.book(book.id, .folder), .book(book.id, .rate)]
        )
        let merge = SyncRowMerge.make(applying: application, start: start, current: current, added: [])
        XCTAssertEqual(merge.library.books[0].folderPath, "New")
        XCTAssertEqual(merge.library.books[0].localWPM, 222)
        XCTAssertEqual(merge.staleBookIDs, [book.id])
    }

    /// Fields are independent: a field the person changed meanwhile stands,
    /// and another the merge changed still lands (review item 2).
    func testAFieldChangedMeanwhileDoesNotHoldBackTheOthers() {
        let book = makeBook("Two Fields")
        let start = Library(books: [book])
        var merged = start
        merged.books[0].localWPM = 111
        merged.books[0].localPitch = 1.5
        var current = start
        current.books[0].localWPM = 222
        let merge = SyncRowMerge.make(applying: makeApplication(library: merged), start: start, current: current, added: [])
        XCTAssertEqual(merge.library.books[0].localWPM, 222)
        XCTAssertEqual(merge.library.books[0].localPitch, 1.5)
        XCTAssertEqual(merge.changedBookIDs, [book.id])
    }

    /// A bookmark the person added meanwhile stays, beside the merge's.
    func testABookmarkAddedMeanwhileStaysBesideTheMerges() {
        let book = makeBook("Marks")
        let start = Library(books: [book])
        var merged = start
        merged.books[0].bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 10, label: "theirs")]
        var current = start
        current.books[0].bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 20, label: "mine")]
        let merge = SyncRowMerge.make(applying: makeApplication(library: merged), start: start, current: current, added: [])
        XCTAssertEqual(Set(merge.library.books[0].bookmarks.map(\.label)), ["theirs", "mine"])
    }

    /// A merge made from an older library does not undo what was changed
    /// since: the row keeps the change, and its key is not reported applied.
    func testApplyAgainstAnOlderSourceKeepsTheChangeSince() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Edited Since")
        let source = Library(books: [book])
        model.library = source
        model.updateBook(id: book.id) { $0.localWPM = 222 }
        var merged = source
        merged.books[0].localWPM = 111
        let key = SyncKey.book(book.id, .rate)
        let applied = await model.applySync(makeApplication(library: merged, keys: [key]), from: source)
        XCTAssertEqual(model.bookByID(book.id)?.localWPM, 222)
        XCTAssertFalse(applied.contains(key))
    }

    /// Each kind of key names the book it changes, and a folder's or the
    /// list's option names none.
    func testKeysNameTheirBooks() {
        let book = UUID()
        XCTAssertEqual(SyncKey.book(book, .title).bookID, book)
        XCTAssertEqual(SyncKey.bookmark(book: book, id: UUID()).bookID, book)
        XCTAssertEqual(SyncKey.readingList(book: book).bookID, book)
        XCTAssertNil(SyncKey.folder(UUID(), .name).bookID)
        XCTAssertNil(SyncKey.readingListOption(.continuation).bookID)
    }

    // MARK: - The Host

    /// A sync may not change the library while its index is being recovered.
    func testAnIndexInRecoveryRefusesASync() async {
        let model = LibraryViewModel(initializeServices: false)
        XCTAssertTrue(model.maySyncNow)
        model.library = Library(books: [makeBook("Waiting")])
        let application = makeApplication(library: Library(), add: [makeNewBook("Never Added")])
        model.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: TextMouthPaths.libraryIndexFile, quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile), byteCount: 0
        ))
        XCTAssertFalse(model.maySyncNow)
        let applied = await model.applySync(application)
        XCTAssertTrue(applied.isEmpty)
        XCTAssertEqual(model.library.books.count, 1)
    }

    /// A sync may change the library only once recovery has ended, and not
    /// while an operation holds the storage work (FR43): so a library
    /// emptied by recovery is never recorded as every book removed.
    func testMaySyncNowFollowsRecoveryAndHeldStorageWork() throws {
        let model = LibraryViewModel(initializeServices: false)
        XCTAssertTrue(model.maySyncNow)
        model.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: TextMouthPaths.libraryIndexFile, quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile), byteCount: 0
        ))
        XCTAssertFalse(model.maySyncNow, "recovery under way")
        model.indexRecovery = nil
        XCTAssertTrue(model.maySyncNow, "recovery over")
        let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
        XCTAssertFalse(model.maySyncNow, "storage work held")
        hold.release()
        XCTAssertTrue(model.maySyncNow, "storage work released")
    }

    /// A new book joins as a placeholder in the library, its keys applied.
    func testApplyAddsAPlaceholderBook() async throws {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let newBook = makeNewBook("From Another Device")
        let key = SyncKey.book(newBook.book.id, .presence)
        let applied = await model.applySync(makeApplication(library: Library(), add: [newBook], keys: [key]))
        XCTAssertEqual(applied, [key])
        let added = try XCTUnwrap(model.bookByID(newBook.book.id))
        made.append(added.tmbDirectory)
        XCTAssertEqual(added.md5Hash, newBook.content.md5Hash)
        let package = SyncPlaceholder.packageDirectory(of: added, in: TextMouthPaths.libraryDir)
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: package, contentFile: added.bookFileURL))
    }

    /// Remove from Library Only keeps a book's package and marks it, or leaves it to another book that uses it (B328). When
    /// another device brings the book back, it gets a package of its own. In the kept one it left the library again at
    /// every launch, and none of its places were saved with it; in the other book's, it took that one's record away.
    func testABookBroughtBackLeavesThePackageKeptFromIt() async throws {
        for isShared in [false, true] {
            let model = LibraryViewModel(initializeServices: false)
            let newBook = makeNewBook("Brought Back")
            // Under its usual name, as an import makes it.
            let kept = try SyncPlaceholder.makePackage(for: newBook, storeID: UUID())
            made.append(kept.tmbDirectory)
            try Data("Kept words".utf8).write(to: kept.bookFileURL)
            /// The files of the kept package, by name.
            func keptFiles() throws -> [String: Data] {
                let names = try FileManager.default.contentsOfDirectory(atPath: kept.tmbDirectory.path)
                return try Dictionary(uniqueKeysWithValues: names.map { name in
                    (name, try Data(contentsOf: kept.tmbDirectory.appendingPathComponent(name)))
                })
            }
            var staying = kept.withID(UUID())
            // A new book with the checksum of one that is here stays out.
            staying.md5Hash = "another"
            model.library = Library(books: isShared ? [kept, staying] : [kept])
            model.removeBooksFromLibraryOnly([kept])
            XCTAssertNil(model.bookByID(kept.id))
            let before = try keptFiles()

            _ = await model.applySync(makeApplication(library: model.library, add: [newBook]))

            let back = try XCTUnwrap(model.bookByID(kept.id))
            made.append(back.tmbDirectory)
            XCTAssertEqual(try keptFiles(), before, "the listener's files are as they were")
            if isShared { XCTAssertEqual(try BookInfo.load(from: kept.tmbDirectory).metadata.bookID, staying.id) }
            XCTAssertEqual(try BookInfo.load(from: back.tmbDirectory).metadata.bookID, kept.id)
            var launched = model.library
            RemovedFromLibraryMarker.removeRetiredBooks(from: &launched)
            XCTAssertEqual(launched.books.map(\.id), isShared ? [staying.id, kept.id] : [kept.id], "the next launch keeps the book")
            let again = try SyncPlaceholder.makePackage(for: newBook, storeID: UUID())
            XCTAssertEqual(again.tmbDirectoryName, back.tmbDirectoryName, "a merge made again leaves no second package")
        }
    }

    /// Another device's new book is left out when a row here has its checksum, which can be wrong: an audiobook keeps its
    /// archive's when a track of it is edited, and a text can have that of a file it had once. The new book then never
    /// came, and nothing said so (B269). The next sync adds it now. A book that is here already stays one book, as does one
    /// whose file is in the cloud, which isn't downloaded, and nothing is looked at twice.
    func testANewBookThatAWrongChecksumHidComesWithTheNextSync() async throws {
        let model = LibraryViewModel(initializeServices: false)
        /// Makes an empty package for a book named `title`.
        func makePackage(_ title: String) throws -> URL {
            let package = TextMouthPaths.libraryDir.appendingPathComponent("\(title)-\(UUID().uuidString).tmb", isDirectory: true)
            made.append(package)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            return package
        }
        /// An audiobook of two tracks, known by the checksum of the archive it came from.
        func makeTracks(_ title: String) throws -> Book {
            let package = try makePackage(title)
            let audio = package.appendingPathComponent("audio", isDirectory: true)
            try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
            for name in ["1.wav", "2.wav"] {
                try AudioTestFixtures.writeIdentityRamp(to: audio.appendingPathComponent(name), frames: 16_000, sampleRate: 8_000)
            }
            return Book(
                title: title, format: .audio, filePath: audio.path, md5Hash: "archive-\(UUID().uuidString)",
                tmbDirectoryName: package.lastPathComponent
            )
        }
        /// A text whose row has `checksum`, or its file's own.
        func makeText(_ title: String, checksum: String? = nil) throws -> Book {
            let package = try makePackage(title)
            let file = package.appendingPathComponent("\(title).txt")
            try Data("The text of \(title).".utf8).write(to: file)
            return Book(
                title: title, format: .txt, filePath: file.path, md5Hash: try checksum ?? FileImportService.md5Hash(of: file),
                tmbDirectoryName: package.lastPathComponent
            )
        }
        let edited = try makeTracks("Edited"), replaced = try makeText("Replaced", checksum: "old-\(UUID().uuidString)")
        let untouched = try makeTracks("Untouched"), same = try makeText("Same"), away = try makePlaceholder("Away")
        let mine = [edited, replaced, untouched, same, away]
        model.library = Library(books: mine)
        let session = try await AudioEditSession.open(bookID: edited.id, audioFile: "audio/1.wav", in: model)
        try await session.perform(.trimEnd(at: 1))
        _ = try await session.save()
        session.close()
        XCTAssertNotEqual(model.bookByID(edited.id)?.md5Hash, edited.md5Hash)
        // An editor before 0.6.16 left the archive's checksum. Recreate
        // that old row to check the repair at sync independently of FU126.
        model.updateBook(id: edited.id) { row in
            row.md5Hash = edited.md5Hash
            row.audioImportHash = nil
        }
        XCTAssertEqual(model.library.books.map(\.md5Hash), mine.map(\.md5Hash), "the edit leaves the archive's checksum")

        // The other device has a book with each of the five checksums.
        let theirs = mine.map { SyncTestFixtures.book(title: $0.title, md5: $0.md5Hash) }
        let registers = SyncTestFixtures.registers(theirs.flatMap { SyncTestFixtures.presence(of: $0, wall: 5) })
        /// One sync, with the look that it starts. Returns the titles of the other device's books that are here after it.
        func sync() async -> Set<String> {
            _ = await model.applySync(SyncMerge.apply(registers, to: model.library, voices: nil), from: model.library)
            await model.checksumLook?.value
            let arrived = model.library.books.filter { book in !mine.contains { $0.id == book.id } }
            made += arrived.map(\.tmbDirectory)
            return Set(arrived.map(\.title))
        }

        let first = await sync()
        XCTAssertEqual(first, [])
        let look = try XCTUnwrap(model.checksumLook)
        XCTAssertNotEqual(model.bookByID(edited.id)?.md5Hash, edited.md5Hash)
        XCTAssertEqual(model.bookByID(edited.id)?.audioImportHash, edited.md5Hash)
        XCTAssertEqual(model.bookByID(replaced.id)?.md5Hash, try FileImportService.md5Hash(of: replaced.bookFileURL))
        for book in [untouched, same, away] { XCTAssertEqual(model.bookByID(book.id)?.md5Hash, book.md5Hash, book.title) }

        let second = await sync()
        XCTAssertEqual(second, ["Edited", "Replaced"])
        let third = await sync()
        XCTAssertEqual(third, ["Edited", "Replaced"])
        XCTAssertEqual(model.checksumLook, look, "the files were looked at again")
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: away.tmbDirectory, contentFile: away.bookFileURL))
    }

    /// After a fetch the row's file path is the content file as the store
    /// names it, in the book's package; a path already right, a missing
    /// content path, and a book that is gone change nothing.
    func testAFetchSetsTheRowsFilePathToTheContentPath() throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Fetched")
        model.library = Library(books: [book])
        model.syncDidFetch(bookID: book.id, contentPath: "Original Name.txt")
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.filePath, book.tmbDirectory.appendingPathComponent("Original Name.txt").path)
        model.syncDidFetch(bookID: book.id, contentPath: nil)
        model.syncDidFetch(bookID: UUID(), contentPath: "Other.txt")
        XCTAssertEqual(model.bookByID(book.id)?.filePath, row.filePath)
    }

    /// What a fetch names is what the import gave the row, for each kind of book whose package holds several files: a
    /// folder of tracks, an RTFD document, and a DAISY book. So the other device opens the book as this one does; a row
    /// naming the folder's first track found none of them.
    func testAFetchNamesABookOfSeveralFilesAsItsImportDid() async throws {
        let sources = try makeSandboxDirectory("sync-several-files")
        let tracks = sources.appendingPathComponent("Harbour Tour", isDirectory: true)
        for name in ["01.wav", "02.wav"] { try AudioTestFixtures.writeSilence(to: tracks.appendingPathComponent(name)) }
        let document = try DAISYPackageFixtures.writeFolder(
            ["TXT.rtf": "{\\rtf1\\ansi Splice the rope, then test it.}"], named: "Splices.rtfd", in: sources
        )
        let daisy = try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.navigationBook, named: "Rope Splicing", in: sources)
        let folderPath = "Sync Several Files \(UUID().uuidString.prefix(8))"
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
        let drive = SyncTestDrive(root: sources.appendingPathComponent("cloud", isDirectory: true))
        let store = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let backup = StoreBackup(folder: store, storeID: storeID, staging: sources.appendingPathComponent("Up", isDirectory: true))
        let fetch = StoreFetch(folder: store, storeID: storeID, staging: sources.appendingPathComponent("Down", isDirectory: true))
        let model = LibraryViewModel(initializeServices: false)
        for (source, expected) in [(tracks, "audio"), (document, "Splices.rtfd"), (daisy, "ncc.html")] {
            let imported = try FileImportService.importFileWithReport(from: source, toFolder: folderPath).book
            XCTAssertEqual(imported.filePath, imported.tmbDirectory.appendingPathComponent(expected).path)
            let copy = try backup.back(up: imported.tmbDirectory, bookID: imported.id, source: expected)

            // The other device's book, with none of its files here yet.
            let other = try makePlaceholder(imported.title)
            try StoreFetch.write(
                StoreFetch.placeholderPointer(storeID: storeID, manifestName: copy.manifestName, manifest: copy.manifest), in: other.tmbDirectory
            )
            model.library = Library(books: [other])
            let named = try await fetch.fetch(package: other.tmbDirectory)
            model.syncDidFetch(bookID: other.id, contentPath: named)
            XCTAssertEqual(model.bookByID(other.id)?.filePath, other.tmbDirectory.appendingPathComponent(expected).path)
        }
    }

    /// Another device, where two books have a package each, converted the file
    /// of one, and it comes here under its new name. Here they share the
    /// package, so the other names the new file as well (B321).
    func testAFileUnderANewNameIsNamedByBothBooksOfThePackage() throws {
        let model = LibraryViewModel(initializeServices: false)
        var book = try makePlaceholder("Described")
        book.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        model.library = Library(books: [book, book.withID(UUID())])
        let content = makeNewBook("Described").content
        XCTAssertNotEqual(content.md5Hash, book.md5Hash)
        model.syncDidUpdateContent(
            bookID: book.id, content: content,
            outcome: StoreUpdateOutcome(contentPath: "Renamed.txt", changedContent: true)
        )

        XCTAssertEqual(model.library.books.map(\.fileInPackage), ["Renamed.txt", "Renamed.txt"])
        XCTAssertEqual(model.library.books.map(\.md5Hash), [content.md5Hash, content.md5Hash])
        XCTAssertTrue(model.library.books.allSatisfy { $0.cacheFormatVersion == nil })
    }

    /// Picture descriptions another device made reach this device's text (B37): its text is written with them,
    /// so it is marked to be read again, and nothing else of the row changes. An update that only kept this
    /// device's own files changes nothing.
    func testDescriptionsFromAnotherDeviceMarkTheTextToBeReadAgain() throws {
        let model = LibraryViewModel(initializeServices: false)
        var book = try makePlaceholder("Described")
        book.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        model.library = Library(books: [book])
        let content = makeNewBook("Described").content
        model.syncDidUpdateContent(bookID: book.id, content: content, outcome: StoreUpdateOutcome(contentPath: "Described.txt", keptLocalChanges: true))
        XCTAssertEqual(model.bookByID(book.id)?.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, "nothing came in")

        model.syncDidUpdateContent(
            bookID: book.id, content: content,
            outcome: StoreUpdateOutcome(contentPath: "Described.txt", changedPaths: [TextMouthPaths.pictureDescriptionsFileName])
        )
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertNil(row.cacheFormatVersion, "the text is written with the descriptions, so it must be read again to hold them")
        XCTAssertEqual(row.filePath, book.filePath, "the book's own file did not change")
        XCTAssertEqual(row.md5Hash, book.md5Hash)
        XCTAssertEqual(row.format, book.format)
    }

    /// What a row learned of its book's new file is on the disk once the sync has had the library saved, before it notes the
    /// file as taken: a stop right after that loses nothing (FU109).
    func testTheSyncHasTheLibrarySavedAtOnce() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Saved At Once"), content = makeNewBook("Saved At Once").content
        model.library = Library(books: [book])
        XCTAssertNotEqual(book.md5Hash, content.md5Hash)
        model.syncDidUpdateContent(bookID: book.id, content: content, outcome: StoreUpdateOutcome(changedContent: true))
        let isSaved = await model.syncSaveRows()
        XCTAssertTrue(isSaved)
        LibraryPersistenceService._discardPendingIndexSaveForTesting()
        let saved = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(saved.books.first { $0.id == book.id }?.md5Hash, content.md5Hash)
    }

    /// The sync is told which files couldn't be written, as the next start finds something older in them (B120, B379).
    func testTheSyncIsToldWhatCouldNotBeSaved() {
        let center = cleanSharedFailureCenter()
        let model = LibraryViewModel(initializeServices: false)
        XCTAssertEqual(model.syncUnsavedRecords, SyncUnsavedRecords())
        let book = UUID(), full = CocoaError(.fileWriteOutOfSpace)
        center.recordFailure(.bookRecord(bookID: book, title: "Tides"), path: "bookInfo.json", error: full)
        XCTAssertEqual(model.syncUnsavedRecords, SyncUnsavedRecords(books: [book]))
        center.recordFailure(.statistics, path: "reading_stats.json", error: full)
        center.recordFailure(.libraryIndex, path: "library.json", error: full)
        XCTAssertEqual(model.syncUnsavedRecords, SyncUnsavedRecords(index: true, books: [book]))
    }

    /// The sync is told once which subscriptions were deleted: one that it brought may have reached no file (B381).
    func testTheSyncIsToldWhichFeedsWereDeleted() async throws {
        let model = LibraryViewModel(initializeServices: false)
        await model.feeds.store.load()
        let feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.org/tides")), folderID: UUID(), subscribedDate: Date())
        model.feeds.store.add(FeedRecord(feed: feed))
        model.feeds.store.remove(feed.id)
        await model.feeds.store.flush()
        XCTAssertEqual(model.syncUnsavedRecords.deletedFeeds, [feed.id])
        model.syncDidRecordFeeds([:])
        XCTAssertEqual(model.syncUnsavedRecords.deletedFeeds, [])
    }

    /// Two devices changed the book's file at once (B161): the listener hears it once, and whose file is in use, both where
    /// this device's stays the book, which changes nothing of the row, and where the other's takes its place, which the row
    /// then opens. An ordinary update says nothing.
    func testBothFilesKeptIsSaidOnce() throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Tides"), content = makeNewBook("Tides").content
        let own = book.bookFileURL.lastPathComponent, others = "Tides.txt"
        XCTAssertNotEqual(own, others)
        model.library = Library(books: [book])
        let ownIsUsed = SyncWording.keptBothFiles(bookTitle: "Tides", usesOwnFile: true)
        let othersIsUsed = SyncWording.keptBothFiles(bookTitle: "Tides", usesOwnFile: false)
        for (outcome, words, opened) in [
            (StoreUpdateOutcome(contentPath: own, keptLocalChanges: true, keptBothFiles: true, usesOwnFile: true), [ownIsUsed], own),
            (StoreUpdateOutcome(contentPath: others, changedPaths: [others], changedContent: true, keptBothFiles: true), [othersIsUsed], others),
            (StoreUpdateOutcome(contentPath: others, changedPaths: [others], changedContent: true), [], others),
        ] {
            let before = VoiceOverAnnouncer.recordedAnnouncements.count
            model.syncDidUpdateContent(bookID: book.id, content: content, outcome: outcome)
            let said = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before).map(\.message)
            XCTAssertEqual(said.filter { [ownIsUsed, othersIsUsed].contains($0) }, words)
            XCTAssertEqual(model.bookByID(book.id)?.filePath, book.tmbDirectory.appendingPathComponent(opened).path)
        }
    }

    /// A title that comes by sync stays though the audiobook's own manifest.json still holds the old one, as it does until the
    /// other device's file is here, and so it does when a file with an old title comes. A title typed into the file here is
    /// taken, though other files of the book came since (B280).
    func testASyncedTitleIsNotTakenBackByTheAudiobooksManifest() async throws {
        let world = try makeIntegrationWorld("Synced Title Host")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let source = world.library.library
        var merged = source
        merged.books[try XCTUnwrap(merged.books.firstIndex { $0.id == book.id })].title = "Night Pilots"
        let applied = await world.library.applySync(makeApplication(library: merged, keys: [.book(book.id, .title)]), from: source)
        XCTAssertEqual(applied, [.book(book.id, .title)])

        /// Looks at the manifest as the launch does, and gives the title the library then has.
        func titleAfterALook() throws -> String? {
            if case .adopted(let edit) = BookManifestEditSessions.shared.look(at: try XCTUnwrap(world.library.bookByID(book.id))) {
                world.library.commitManifestEdit(edit)
            }
            return world.library.bookByID(book.id)?.title
        }
        XCTAssertEqual(try titleAfterALook(), "Night Pilots", "the old manifest took the title back")

        /// Writes `title` into the manifest, and tells the library that the files at `paths` came from the other device.
        func bring(_ paths: [String], withTitle title: String) throws {
            try Data("{\"title\": \"\(title)\"}".utf8).write(to: book.bookFileURL.appendingPathComponent("manifest.json"))
            world.library.syncDidUpdateContent(
                bookID: book.id, content: makeNewBook("Harbour Pilots").content, outcome: StoreUpdateOutcome(changedPaths: paths)
            )
        }
        try bring([book.bookFileURL.lastPathComponent + "/manifest.json"], withTitle: "The Pilots")
        XCTAssertEqual(try titleAfterALook(), "Night Pilots", "a manifest that came took the title back")
        world.library.syncDidFetch(bookID: book.id, contentPath: nil)
        XCTAssertEqual(try titleAfterALook(), "Night Pilots", "a downloaded manifest took the title back")
        try bring([TextMouthPaths.transcriptFileName], withTitle: "Dusk Pilots")
        XCTAssertEqual(try titleAfterALook(), "Dusk Pilots", "a title typed into the file here was passed over")
    }

    /// Another edition's file can have another ISBN, and each device reads
    /// that for itself. The old one goes with the old file: kept, it made the
    /// new edition a copy of any book with the old ISBN in Find Duplicate
    /// Books (FR91). An update that brings no new file leaves it.
    func testAnotherEditionTakesTheOldISBNWithIt() throws {
        let model = LibraryViewModel(initializeServices: false)
        var book = try makePlaceholder("Edition")
        book.epubISBN = "9780000000002"
        model.library = Library(books: [book])
        var content = makeNewBook("Edition").content
        content.md5Hash = "another edition"
        let kept = StoreUpdateOutcome(contentPath: "Edition.txt", changedPaths: [TextMouthPaths.pictureDescriptionsFileName])
        model.syncDidUpdateContent(bookID: book.id, content: content, outcome: kept)
        XCTAssertEqual(model.bookByID(book.id)?.epubISBN, "9780000000002")

        let changed = StoreUpdateOutcome(contentPath: "Edition.txt", changedPaths: ["Edition.txt"], changedContent: true)
        model.syncDidUpdateContent(bookID: book.id, content: content, outcome: changed)
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.md5Hash, "another edition")
        XCTAssertNil(row.epubISBN)
    }

    /// Another device gave a book the file that a second book here holds. The two are identical now, and the old file has
    /// only its Keep Both copy left. With the old checksum, Find Duplicate Books listed that copy beside the changed book,
    /// and removing it deleted the last one of the file (B218).
    func testABookGivenAnothersFileIsNoCopyOfItsOldOne() throws {
        let model = LibraryViewModel(initializeServices: false)
        let changed = try makePlaceholder("Changed"), holdsTheNewFile = makeBook("Holds the New File")
        var holdsTheOldFile = makeBook("Holds the Old File")
        holdsTheOldFile.md5Hash = changed.md5Hash
        model.library = Library(books: [changed, holdsTheNewFile, holdsTheOldFile])
        var content = makeNewBook("Changed").content
        content.md5Hash = holdsTheNewFile.md5Hash
        /// The books that Identical File lists together.
        func identical() -> [Set<UUID>] {
            DuplicateFinderEngine.findDuplicates(books: model.booksForDuplicateScan, filters: [.md5Hash], isbnCache: [:])
                .map { Set($0.books.map(\.id)) }
        }
        XCTAssertEqual(identical(), [[changed.id, holdsTheOldFile.id]])

        let outcome = StoreUpdateOutcome(contentPath: "Changed.txt", changedPaths: ["Changed.txt"], changedContent: true)
        model.syncDidUpdateContent(bookID: changed.id, content: content, outcome: outcome)

        XCTAssertEqual(identical(), [[changed.id, holdsTheNewFile.id]])
    }

    /// A book busy in the synchronous sense (a reader open now, its audio
    /// being edited) is not removed, though the published set lags (review item 8).
    func testABusyBookIsNotRemoved() async throws {
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        let editing = try makePlaceholder("Editing")
        model.library = Library(books: [editing])
        model.audioEditActivity.setOpenInReaders([editing.id])
        let key = SyncKey.book(editing.id, .presence)
        let applied = await model.applySync(makeApplication(library: Library(), remove: [editing.id], keys: [key]))
        XCTAssertNotNil(model.bookByID(editing.id))
        XCTAssertFalse(applied.contains(key))
    }

    /// The device a reader hears the place came from is the writer of the
    /// place's own key, not the device heard from last (round 2, item 2).
    func testTheDeviceNamedIsTheWriterOfThePlace() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Written Elsewhere")
        model.library = Library(books: [book])
        model.audioEditActivity.setOpenInReaders([book.id])
        model.syncDeviceName = { key in key == .book(book.id, .position) ? "iPad" : "iPhone" }
        var heard: [String] = []
        let subscription = model.syncedReadingStates.sink { heard.append($0.device) }
        defer { subscription.cancel() }
        var merged = model.library
        var place = ReadingPosition(chapterIndex: 0, characterOffset: 40)
        place.lastUpdated = Date(timeIntervalSince1970: 1_790_000_500)
        merged.books[0].readingPosition = place
        let key = SyncKey.book(book.id, .position)
        let applied = await model.applySync(makeApplication(library: merged, keys: [key]), from: model.library)
        XCTAssertEqual(applied, [key])
        XCTAssertEqual(heard, ["iPad"])
    }

    /// A folder changed meanwhile never leaves a row in a folder the list
    /// lacks: the folders the moved rows need are added (round 2, item 5).
    func testARowNeverMovesIntoAFolderTheListLacks() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Moved Into New")
        let own = BookFolder(name: "Own Shelf \(UUID().uuidString.prefix(6))")
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(own.fullPath, isDirectory: true))
        let start = Library(books: [book])
        model.library = start
        // The person makes a folder after the merge was computed.
        var edited = start
        edited.folders = [own]
        model.library = edited
        let landing = BookFolder(name: "Landing \(UUID().uuidString.prefix(6))")
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(landing.fullPath, isDirectory: true))
        var merged = start
        merged.folders = [landing]
        merged.books[0].folderPath = landing.fullPath
        _ = await model.applySync(makeApplication(library: merged, moves: true, keys: [.book(book.id, .folder)]), from: start)
        let paths = Set(model.library.folders.map(\.fullPath))
        XCTAssertTrue(paths.contains(own.fullPath), "the person's folder stays")
        for row in model.library.books where !row.folderPath.isEmpty {
            XCTAssertTrue(paths.contains(row.folderPath), "\(row.folderPath) is in the list")
        }
    }

    /// The directory a folder of the hosted library has, removed after the test.
    private func expectDirectory(named name: String) {
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true))
    }

    /// The listener makes a folder while the packages of new books are being made, so the merge's folders wait for the
    /// next sync. A new book brings its own folder all the same: in none, it would show in no folder here, and be
    /// sent to the top level on the other devices.
    func testANewBookBringsItsFolderThoughFoldersChangedMeanwhile() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let own = BookFolder(name: "Own Shelf \(UUID().uuidString.prefix(6))")
        let landing = BookFolder(name: "Landing \(UUID().uuidString.prefix(6))")
        for folder in [own, landing] { expectDirectory(named: folder.name) }
        var newBook = makeNewBook("Arrives in a Folder")
        newBook.book.folderPath = landing.fullPath
        let start = Library()
        var merged = start, current = start
        merged.folders = [landing]
        current.folders = [own]
        model.library = current
        let keys: Set<SyncKey> = [.folder(landing.id, .presence), .book(newBook.book.id, .folder)]
        let applied = await model.applySync(makeApplication(library: merged, add: [newBook], keys: keys), from: start)
        let row = try XCTUnwrap(model.bookByID(newBook.book.id))
        made.append(row.tmbDirectory)
        XCTAssertEqual(applied, keys, "the folder landed, so the next record doesn't send it as the listener's")
        XCTAssertEqual(Set(model.library.folders.map(\.id)), [own.id, landing.id])
        XCTAssertEqual(row.folderPath, landing.fullPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: row.tmbDirectory.path))
    }

    /// A book imported into a folder while a merge that renames it is on its way into the library goes along with the
    /// folder, and so does its package.
    func testABookImportedMeanwhileGoesWithItsRenamedFolder() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let folder = BookFolder(name: "Before \(UUID().uuidString.prefix(6))"), name = "After \(UUID().uuidString.prefix(6))"
        for directory in [folder.name, name] { expectDirectory(named: directory) }
        var start = Library()
        start.folders = [folder]
        let rename = SyncTestFixtures.entry(.folder(folder.id, .name), .string(name), wall: 5)
        let application = SyncMerge.apply(SyncTestFixtures.registers([rename]), to: start, voices: nil)
        let book = try makePlaceholder("Imported Meanwhile", folderPath: folder.name)
        var current = start
        current.books = [book]
        model.library = current
        _ = await model.applySync(application, from: start)
        let row = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(row.folderPath, name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: row.tmbDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// A book whose package is gone, and that the sync folder doesn't hold either, keeps no merge that renames its folder
    /// from landing (B173): the merge lands whole or not at all, so nothing of the other devices would arrive here again.
    func testABookWithoutItsPackageHoldsNoMergeBack() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let folder = BookFolder(name: "Before \(UUID().uuidString.prefix(6))"), name = "After \(UUID().uuidString.prefix(6))"
        for directory in [folder.name, name] { expectDirectory(named: directory) }
        let lost = makeBook("Lost", folderPath: folder.name)
        var start = Library(books: [lost])
        start.folders = [folder]
        let rename = SyncTestFixtures.entry(.folder(folder.id, .name), .string(name), wall: 5)
        model.library = start
        _ = await model.applySync(SyncMerge.apply(SyncTestFixtures.registers([rename]), to: start, voices: nil), from: start)
        XCTAssertEqual(model.library.folders.map(\.name), [name])
        XCTAssertEqual(model.bookByID(lost.id)?.folderPath, name)
    }

    /// The library is moved to another place while a merge's new book gets its package. The library there takes nothing
    /// of the merge: the package stays behind, so the row would name one that isn't there.
    func testALibraryMovedMeanwhileTakesNothingOfTheMerge() async throws {
        _ = try makeCurrentDataDirectory("SyncBeforeTheMove")
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let newBook = makeNewBook("Left Behind")
        let application = makeApplication(library: Library(), add: [newBook], keys: [.book(newBook.book.id, .content)])
        // Both start on the main actor, in this order, so the library moves as soon as the apply waits for the package,
        // which is made off it.
        let applying = Task { await model.applySync(application, from: Library()) }
        let moving = Task { try makeCurrentDataDirectory("SyncAfterTheMove") }
        let applied = await applying.value
        _ = try await moving.value
        XCTAssertEqual(applied, [])
        XCTAssertNil(model.bookByID(newBook.book.id))
    }

    /// A key left alone lands at the next sync: a row changed meanwhile is
    /// merged again once it is as it was, and an open book is removed once
    /// it is closed (round 2, item 10).
    func testADeferredRemovalLandsAtTheNextSync() async throws {
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Open Then Closed")
        model.library = Library(books: [book])
        let key = SyncKey.book(book.id, .presence)
        let removal = makeApplication(library: Library(), remove: [book.id], keys: [key])
        model.audioEditActivity.setOpenInReaders([book.id])
        let first = await model.applySync(removal)
        XCTAssertFalse(first.contains(key))
        model.audioEditActivity.setOpenInReaders([])
        let second = await model.applySync(removal)
        XCTAssertTrue(second.contains(key))
        XCTAssertNil(model.bookByID(book.id))
    }

    /// A book being fetched (downloading) is not removed.
    func testABookBeingFetchedIsNotRemoved() async throws {
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Being Fetched")
        model.library = Library(books: [book])
        BookCloudStates.shared.record(.downloading(.notStarted), for: book.id)
        addTeardownBlock { @MainActor in BookCloudStates.shared.record(.inCloud, for: book.id) }
        let key = SyncKey.book(book.id, .presence)
        let applied = await model.applySync(makeApplication(library: Library(), remove: [book.id], keys: [key]))
        XCTAssertNotNil(model.bookByID(book.id))
        XCTAssertFalse(applied.contains(key))
    }

    /// A keep a person just made stays over a set from a run that ended
    /// before it was recorded, and goes once a set agrees (round 2, item 3).
    func testAKeepStaysOverAnOlderRunsSet() {
        let kept = KeptBooks(file: nil)
        let book = UUID()
        kept.noteSyncedChange(keeping: true, [book])
        kept.setSyncedBooks([])
        XCTAssertTrue(kept.isKeptOnAllDevices(book), "the old run's set does not undo it")
        kept.setSyncedBooks([book])
        XCTAssertTrue(kept.isKeptOnAllDevices(book))
        kept.setSyncedBooks([])
        XCTAssertFalse(kept.isKeptOnAllDevices(book), "once agreed, the sync's set rules")
        kept.noteSyncedChange(keeping: false, [book])
        kept.setSyncedBooks([book])
        XCTAssertFalse(kept.isKeptOnAllDevices(book), "a stop stays over an older set too")
    }

    /// An abrupt quit after an apply must not leave the old list on
    /// disk while the baseline already includes the new entry.
    func testListIsOnDiskBeforeAcknowledgingTheMerge() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let row = makeBook("Listed elsewhere")
        model.library = Library(books: [row])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        var incoming = model.library
        incoming.readingList = ReadingList(bookIDs: [row.id])
        let key = SyncKey.readingList(book: row.id)
        let applied = await model.applySync(makeApplication(library: incoming, keys: [key]))
        XCTAssertTrue(applied.contains(key))
        LibraryPersistenceService._discardPendingIndexSaveForTesting()
        let saved = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(saved.readingList.bookIDs, [row.id])
    }

    /// A remote rename carries the local order of the folder and of its child,
    /// including a sort chosen after the sync read the library (B111).
    func testSyncedRenameTakesCurrentSortOrders() async {
        let model = LibraryViewModel(initializeServices: false)
        let parent = BookFolder(name: "Before " + UUID().uuidString)
        let child = BookFolder(name: "Talks", parentPath: parent.fullPath)
        let name = "After " + UUID().uuidString
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(name, isDirectory: true))
        let first = FolderSortSetting(sortField: .author, sortAscending: true)
        let latest = FolderSortSetting(sortField: .author, sortAscending: false)
        var start = Library()
        start.folders = [parent, child]
        start.folderSortSettings = [parent.fullPath: first, child.fullPath: first]
        let rename = SyncTestFixtures.entry(.folder(parent.id, .name), .string(name), wall: 5)
        let application = SyncMerge.apply(SyncTestFixtures.registers([rename]), to: start, voices: nil)
        model.library = start
        model.library.folderSortSettings[child.fullPath] = latest
        _ = await model.applySync(application, from: start)
        XCTAssertEqual(model.library.folderSortSettings, [name: first, name + "/Talks": latest])
    }

    /// A merge that puts a book in a new folder moves its package there,
    /// through the library transition, and the keys are applied.
    func testApplyMovesAPackageIntoANewFolder() async throws {
        let model = LibraryViewModel(initializeServices: false)
        let book = try makePlaceholder("Mover")
        model.library = Library(books: [book])
        var merged = model.library
        let folder = BookFolder(name: "Synced Shelf \(UUID().uuidString.prefix(6))")
        made.append(TextMouthPaths.libraryDir.appendingPathComponent(folder.fullPath, isDirectory: true))
        merged.folders = [folder]
        merged.books[0].folderPath = folder.fullPath
        let key = SyncKey.book(book.id, .folder)
        let applied = await model.applySync(makeApplication(library: merged, moves: true, keys: [key]))
        XCTAssertEqual(applied, [key])
        let moved = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(moved.folderPath, folder.fullPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.tmbDirectory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
    }

    /// Handing the first book's edit marker to the second is part of
    /// this removal, not a newer local edit that should defer its key.
    func testApplyRemovesBothOwnersEvenWhenTheFirstHasEditedText() async throws {
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        var first = try makePlaceholder("Edited")
        let second = first.withID(UUID())
        first.editedText = EditedText(cacheDigest: "edited", takenAt: Date())
        model.library = Library(books: [first, second])
        let keys: Set<SyncKey> = [.book(first.id, .presence), .book(second.id, .presence)]
        let applied = await model.applySync(
            makeApplication(library: model.library, remove: [first.id, second.id], keys: keys)
        )
        XCTAssertTrue(model.library.books.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.tmbDirectory.path))
        XCTAssertEqual(applied, keys)
    }

    /// A book a person removed elsewhere is removed here, package and row;
    /// one open in a reader waits for the next sync and its key is not applied.
    func testApplyRemovesABookButNotAnOpenOne() async throws {
        keepDeletionsOutOfTheTrash()
        let model = LibraryViewModel(initializeServices: false)
        let gone = try makePlaceholder("Gone")
        let open = try makePlaceholder("Open")
        model.library = Library(books: [gone, open])
        model.openBookIDs = [open.id]
        let keys: Set<SyncKey> = [.book(gone.id, .presence), .book(open.id, .presence)]
        let applied = await model.applySync(
            makeApplication(library: Library(books: [gone, open]), remove: [gone.id, open.id], keys: keys)
        )
        XCTAssertNil(model.bookByID(gone.id))
        XCTAssertNotNil(model.bookByID(open.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.tmbDirectory.path))
        XCTAssertEqual(applied, [.book(gone.id, .presence)])
    }

    /// A merged place is saved in the record as the merge chose it, even
    /// when the record held a later place.
    func testAMergedRecordKeepsTheMergedPlace() async throws {
        let model = LibraryViewModel(initializeServices: false)
        var book = try makePlaceholder("Place")
        var later = ReadingPosition(chapterIndex: 0, characterOffset: 900)
        later.lastUpdated = Date(timeIntervalSince1970: 1_790_000_900)
        book.readingPosition = later
        try book.saveBookInfoThrowing()
        model.library = Library(books: [book])

        // The merge chooses an earlier place.
        var merged = Library(books: [book])
        var earlier = ReadingPosition(chapterIndex: 0, characterOffset: 100)
        earlier.lastUpdated = Date(timeIntervalSince1970: 1_790_000_100)
        merged.books[0].readingPosition = earlier
        _ = await model.applySync(makeApplication(library: merged, keys: [.book(book.id, .position)]))
        LibraryPersistenceService.flushPendingSave()

        XCTAssertEqual(model.bookByID(book.id)?.readingPosition?.characterOffset, 100)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.readingPosition?.characterOffset, 100)
    }

    /// A placeholder is recorded as In Cloud, but a download under way keeps its own state.
    func testPlaceholdersAreRecordedInCloudButNotOverADownload() {
        let states = BookCloudStates()
        let waiting = UUID(), downloading = UUID()
        let progress = BookDownloadProgress(completedFiles: 0, totalFiles: 2, completedBytes: 0, totalBytes: 10)
        states.record(.downloading(progress), for: downloading)
        LibraryViewModel.recordInCloud([waiting, downloading], in: states)
        XCTAssertEqual(states.state(of: waiting), .inCloud)
        XCTAssertEqual(states.state(of: downloading), .downloading(progress))
    }

    /// After each sync a book whose files are away is recorded as In Cloud, which the rows of both apps show. So is
    /// one that lost a track of two, or both, outside TextMouth, though the folder its row names is still there, until its
    /// tracks are put back. It stays in the cloud, as after Remove Download, unlike one whose download stopped after a
    /// track (B149, B203).
    func testASyncRecordsABookThatLostTracksAsInCloud() async throws {
        /// A book whose pointer says that two tracks are here, or only one while its download goes on, and whose
        /// package holds only `left`.
        func makeAudiobook(_ title: String, holding left: [String], isDownloading: Bool = false) throws -> Book {
            var book = try makePlaceholder(title)
            let folder = book.tmbDirectory.appendingPathComponent("audio", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in left { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
            var pointer = try XCTUnwrap(StoreFetch.pointer(in: book.tmbDirectory))
            pointer.files = ["01.mp3", "02.mp3"].map {
                StorePointer.File(
                    path: "audio/" + $0, sha256: String(repeating: "0", count: 64), size: 6, modified: 1,
                    onThisDevice: !isDownloading || left.contains($0)
                )
            }
            try StoreFetch.write(pointer, in: book.tmbDirectory)
            book.filePath = folder.path
            return book
        }
        let model = LibraryViewModel(initializeServices: false)
        let freed = BooksFreedOnPurpose(store: makeSandboxedPreferences("Books deleted outside"))
        model.cloudCommands = LibraryCloudCommands(freedOnPurpose: { freed })
        let oneLeft = try makeAudiobook("One Track Left", holding: ["02.mp3"])
        let stopped = try makeAudiobook("One Track To Come", holding: ["01.mp3"], isDownloading: true)
        let noneLeft = try makeAudiobook("No Track Left", holding: [])
        // The states are recorded in the library's order, so the other books' are settled once the last one's is.
        model.library = Library(books: [oneLeft, stopped, noneLeft])
        model.syncDidApply(keptBookIDs: [], mayDownload: false)
        await waitUntil(BookCloudStates.shared, records: .inCloud, for: noneLeft.id)
        XCTAssertEqual(BookCloudStates.shared.state(of: oneLeft.id), .inCloud)
        XCTAssertEqual(BookCloudStates.shared.state(of: stopped.id), .inCloud)
        XCTAssertEqual([oneLeft, stopped, noneLeft].filter { freed.isHeld($0) }.map(\.title), ["One Track Left", "No Track Left"])

        // One of the two is not enough (B203).
        for name in ["01.mp3", "02.mp3"] {
            XCTAssertEqual(StoreFetch.pointer(in: noneLeft.tmbDirectory)?.files.filter { !$0.onThisDevice }.isEmpty, false, "before \(name)")
            try Data(name.utf8).write(to: noneLeft.bookFileURL.appendingPathComponent(name))
        }
        model.syncDidApply(keptBookIDs: [], mayDownload: false)
        await waitUntil(BookCloudStates.shared, records: .local, for: noneLeft.id)
    }

    /// In a synced library that is not in a cloud folder, the cloud
    /// refresher's call leaves the kept books alone: only a sync's own call
    /// (`afterSync`), which has checked the network, downloads them.
    func testTheRefreshersCallDoesNotDownloadInASyncedLibrary() {
        let model = LibraryViewModel(initializeServices: false)
        let book = makeBook("Kept And Away")
        model.library = Library(books: [book])
        let states = BookCloudStates()
        states.setSyncIsOn(true)
        states.record(.inCloud, for: book.id)
        let kept = KeptBooks(file: nil)
        kept.setSyncedBooks([book.id])
        let commands = LibraryCloudCommands(states: states, kept: kept)
        XCTAssertNil(commands.downloadEvictedKeptBooks(in: model))
    }

    /// Stopping to keep says so, once, only for the books whose keep it
    /// removed; keeping says so for the books it newly keeps.
    func testStoppingToKeepSaysSoOnlyForBooksThatWereKept() {
        let kept = makeBook("Was Kept"), other = makeBook("Never Kept")
        let before = KeptBooks.shared.syncedBookIDs
        addTeardownBlock { @MainActor in KeptBooks.shared.setSyncedBooks(before) }
        KeptBooks.shared.setSyncedBooks([kept.id])

        let stopped = recordingAnnouncements {
            LibraryCloudCommands.shared.setKeptOnAllDevices(false, [kept, other], from: nil)
        }
        XCTAssertEqual(stopped.announcements.map(\.message), [SyncWording.announceStoppedKeeping(title: "Was Kept")])
        XCTAssertFalse(KeptBooks.shared.isKeptOnAllDevices(kept.id))

        let again = recordingAnnouncements {
            LibraryCloudCommands.shared.setKeptOnAllDevices(false, [kept, other], from: nil)
        }
        XCTAssertTrue(again.announcements.isEmpty, "nothing was kept, so nothing is said")

        let keeping = recordingAnnouncements {
            LibraryCloudCommands.shared.setKeptOnAllDevices(true, [other], from: nil)
        }
        XCTAssertEqual(keeping.announcements.map(\.message), [SyncWording.announceKeeping(title: "Never Kept")])
    }

    /// The books kept on all devices are kept on this Mac too, and the
    /// listener's own keep is a different choice.
    func testSyncedBooksAreKept() {
        let kept = KeptBooks(file: nil)
        let book = UUID()
        kept.setSyncedBooks([book])
        XCTAssertTrue(kept.isKept(book))
        XCTAssertTrue(kept.isKeptOnAllDevices(book))
        XCTAssertFalse(kept.contains(book))
        XCTAssertFalse(kept.isKeptOnlyForReadingList(book))
        XCTAssertTrue(kept.keepsAnyBook)
        kept.setSyncedBooks([])
        XCTAssertFalse(kept.isKept(book))
    }
}
