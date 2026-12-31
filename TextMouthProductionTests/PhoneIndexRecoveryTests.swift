import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The iPhone's choices against real index files in the test host's
/// isolated library. No sync folder or network is involved.
@MainActor
final class PhoneIndexRecoveryTests: XCTestCase {
    /// Deleting an empty folder can leave its directory on disk. A readable folder list can distinguish
    /// it from a real empty folder. A cut-off one cannot, so keep both in that case (FU74).
    func testRebuildOnlyAddsEmptyDirectoriesWhenTheFolderListIsLost() throws {
        _ = try makeCurrentDataDirectory("folder-recovery")
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let kept = BookFolder(name: "Talks")
        let left = TextMouthPaths.libraryDir.appendingPathComponent("Removed", isDirectory: true)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)

        try sandbox.stage(.unreadableLayout, of: Library(folders: [kept]), at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.library.folders.map(\.id), [kept.id])
        model.retryLibraryIndex()
        model.buildProvisionalLibrary()
        model.rebuildLibraryIndex()
        XCTAssertEqual(LibraryPersistenceService.load().library?.folders.map(\.id), [kept.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: left.path))

        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let fresh = LibraryViewModel(initializeServices: false)
        fresh.loadLibraryIndex()
        XCTAssertTrue(fresh.library.folders.contains { $0.fullPath == "Removed" })
    }

    /// A list rebuilt from disk leaves out a book whose record or package is only in the cloud or can't be read, and a
    /// folder that can't be listed. The sheet says how many before Rebuild Library Index is chosen, since a short list
    /// would pass for the whole library. A package without a record, as an import cut short leaves it, is no book.
    func testTheSheetCountsTheBooksARebuiltListLeavesOut() throws {
        _ = try makeCurrentDataDirectory("left-out-recovery")
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertEqual(model.indexRecovery?.leftOut, 0)

        /// The record of a new book's package at the top of the library.
        func makeRecord(_ name: String) throws -> URL {
            let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name + ".tmb")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let file = package.appendingPathComponent("timetable.txt")
            try Data("The ferry leaves at noon.".utf8).write(to: file)
            try Book(
                title: name, format: .txt, filePath: file.path, md5Hash: name, tmbDirectoryName: package.lastPathComponent
            ).saveBookInfoThrowing()
            return TextMouthPaths.bookInfoPath(in: package)
        }
        _ = try makeRecord("Here")
        _ = try makeRecord("In the Cloud")
        try Data("{ cut short".utf8).write(to: makeRecord("Damaged"))
        try FileManager.default.removeItem(at: makeRecord("Unfinished"))
        _ = try makeRecord("Download Removed")
        let cloud = MaintenanceFileAccess(isDataless: { item in
            ["In the Cloud.tmb/bookInfo.json", "Download Removed.tmb"].contains { item.path.hasSuffix($0) }
        })
        // Such a folder's listing is refused, as that of one only in the cloud is.
        let closed = TextMouthPaths.libraryDir.appendingPathComponent("Closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(closed.path, 0), 0)
        defer { chmod(closed.path, 0o700) }

        model.migrateOldBooksIfNeeded(access: cloud)

        XCTAssertEqual(model.library.books.map(\.title), ["Here"])
        XCTAssertEqual(model.indexRecovery?.leftOut, 4)
        let words = "Books and folders left out, because their files are only in the cloud or can't be read: 2."
        XCTAssertTrue(LibraryIndexRecoveryText.rebuild(savedCopy: nil, leftOut: 2).contains(words))
        XCTAssertFalse(LibraryIndexRecoveryText.rebuild(savedCopy: nil).contains("left out"))
    }

    /// One episode's record can be unreadable when recovery starts. Try Again must take its row from
    /// the feed index, even when the session already holds another episode of that feed (FU74).
    func testTryAgainKeepsEveryEpisodeOfAPartlyReadFeed() throws {
        let root = try makeCurrentDataDirectory("feed-recovery")
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let feed = UUID()
        /// An episode whose file is here. Only the first one has a readable record at launch.
        func episode(_ name: String) throws -> Book {
            let package = FeedPaths.packageDirectory(named: name + ".tmb", of: feed, in: root)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let file = package.appendingPathComponent("article.txt")
            try Data("The next train leaves at ten.".utf8).write(to: file)
            return Book(
                title: name, format: .txt, filePath: file.path, md5Hash: name,
                tmbDirectoryName: package.lastPathComponent, feedLink: FeedBookLink(feedID: feed, itemID: name)
            )
        }
        let first = try episode("Morning"), second = try episode("Evening")
        try first.saveBookInfoThrowing()
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertNotNil(model.bookByID(first.id))
        XCTAssertNil(model.bookByID(second.id))
        var place = ReadingPosition(chapterIndex: 0, characterOffset: 8)
        place.lastUpdated = Date(timeIntervalSince1970: 1_780_000_000)
        model.updateBook(id: first.id) { $0.readingPosition = place }

        // Both indexes have arrived. The feed's earlier row must not undo the reading done in recovery.
        try sandbox.stageValid(Library(), at: sandbox.indexURL)
        let index = FeedIndex(feedID: feed, books: [first, second])
        try FeedIndexFiles.encoded(index).write(to: FeedPaths.indexFile(of: feed, in: root))
        model.retryLibraryIndex()

        XCTAssertNil(model.indexRecovery)
        XCTAssertEqual(model.bookByID(first.id)?.readingPosition, place)
        XCTAssertEqual(model.bookByID(second.id)?.title, second.title)
        XCTAssertEqual(Set(model.library.books.map(\.id)), [first.id, second.id])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        let restored = FeedIndexFiles.read(feedID: feed, in: root).rows
        XCTAssertEqual(Set(restored.map(\.id)), [first.id, second.id])

        // Rebuild also writes the feeds' indexes. Keep the unreadable
        // second package and the place of a download that went away.
        var away = try episode("Overnight")
        away.readingPosition = place
        try FileManager.default.removeItem(at: away.bookFileURL.deletingLastPathComponent())
        let withPlace = FeedIndex(feedID: feed, books: restored + [away])
        try FeedIndexFiles.encoded(withPlace).write(to: FeedPaths.indexFile(of: feed, in: root))
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let reopened = LibraryViewModel(initializeServices: false)
        reopened.loadLibraryIndex()
        XCTAssertNotNil(reopened.indexRecovery)
        XCTAssertNil(reopened.bookByID(away.id))
        XCTAssertEqual(reopened.library.feedShelf.rows.first { $0.id == away.id }?.readingPosition, place)
        reopened.rebuildLibraryIndex()
        XCTAssertNil(reopened.indexRecovery)
        let saved = FeedIndexFiles.read(feedID: feed, in: root).rows
        XCTAssertEqual(Set(saved.map(\.id)), [first.id, second.id, away.id])
        XCTAssertEqual(saved.first { $0.id == away.id }?.readingPosition, place)
    }

    /// Another download of the same episode may have a new book ID. Its earlier row stays out, even if the
    /// returned index has a second episode to add from that feed.
    func testASecondDownloadKeepsItsOwnRowWhenTheFeedIndexReturns() throws {
        let feed = UUID()
        var episode = try XCTUnwrap(LibraryIndexSandbox.sampleLibrary().books.first)
        episode.feedLink = FeedBookLink(feedID: feed, itemID: "episode")
        let older = episode.withID(UUID())
        var other = episode.withID(UUID())
        other.feedLink = FeedBookLink(feedID: feed, itemID: "other")
        let shelf = LibraryViewModel.feedItems(
            of: Library(books: [episode]), over: Library(feedShelf: FeedShelf(rows: [older, other]))
        )
        XCTAssertEqual(shelf.rows.map(\.id), [episode.id, other.id])
    }

    /// The provisional library knows this feed. A newer index can arrive
    /// before Try Again with no additional readable package to stand in
    /// for it. Saving the provisional rows would erase its other data.
    func testTryAgainLeavesANewerFeedIndexAlone() throws {
        let root = try makeCurrentDataDirectory("feed-newer")
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let feed = UUID()
        let file = FeedPaths.indexFile(of: feed, in: root)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FeedIndexFiles.encoded(FeedIndex(feedID: feed, books: [])).write(to: file)
        // A second feed has a readable index, but no version of this
        // session can edit the newer app's rows in it.
        let other = UUID()
        let otherFile = FeedPaths.indexFile(of: other, in: root)
        try FileManager.default.createDirectory(at: otherFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let first = UnreadableLibraryRow(json: .object(["title": .string("Morning")]))
        let later = UnreadableLibraryRow(json: .object(["title": .string("Overnight")]))
        var index = FeedIndex(feedID: other, books: [], unreadableRows: [first])
        try FeedIndexFiles.encoded(index).write(to: otherFile)
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let model = LibraryViewModel(initializeServices: false)
        model.loadLibraryIndex()
        XCTAssertTrue(model.library.feedShelf.indexedFeedIDs.contains(feed))
        XCTAssertEqual(model.library.feedShelf.unreadableRows[other], [first])

        let newer = try JSONSerialization.data(withJSONObject: ["formatVersion": FeedIndex.currentFormatVersion + 1])
        try newer.write(to: file)
        index.unreadableRows.append(later)
        try FeedIndexFiles.encoded(index).write(to: otherFile)
        try sandbox.stageValid(Library(), at: sandbox.indexURL)
        model.retryLibraryIndex()

        XCTAssertNil(model.indexRecovery)
        XCTAssertTrue(model.library.feedShelf.indexesLeftAlone.contains(feed))
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(model.library))
        XCTAssertEqual(try Data(contentsOf: file), newer)
        XCTAssertEqual(FeedIndexFiles.read(feedID: other, in: root).unreadableRows, [first, later])
    }

    /// Failed retries and every way out of the sheet leave the index
    /// untouched and sync paused. Reopening shows the same temporary list.
    func testRetryAndDismissProtectTheIndex() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let bytes = try sandbox.stage(.truncated, at: sandbox.indexURL)
        let inode = try LibraryIndexSandbox.inode(of: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        var sheet = PhoneIndexRecovery()
        XCTAssertTrue(sheet.isPresented(in: library))
        let temporary = ReadingList(bookIDs: [UUID()])
        library.library.readingList = temporary
        library.syncAfterReadingAgain = { XCTFail("A failed retry must not sync") }
        for expected in 1...2 {
            sheet.choose(.tryAgain, in: library)
            XCTAssertEqual(sheet.attempt, expected)
            XCTAssertTrue(sheet.isPresented(in: library))
            let failure = try XCTUnwrap(library.indexRecovery)
            XCTAssertEqual(failure.lastAttempt, .stillUnreadable(reason: failure.failure.reason))
            XCTAssertEqual(failure.arrangementNotKept, [.readingList, .sortSettings])
        }
        sheet.dismiss(in: library)
        XCTAssertFalse(sheet.isPresented(in: library))
        XCTAssertFalse(library.maySyncNow)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        library.save()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), bytes)
        XCTAssertEqual(try LibraryIndexSandbox.inode(of: sandbox.indexURL), inode)
        library.showIndexRecoveryOptions = true
        XCTAssertTrue(sheet.isPresented(in: library))
        XCTAssertEqual(library.readingList, temporary)
        XCTAssertNotNil(library.indexRecovery?.lastAttempt)
    }

    /// The index came back on its own. Rebuild must refuse to overwrite
    /// it. Only Try Again takes its arrangement and starts a reading sync.
    func testRestoredFileWinsBeforeSyncResumes() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        var sheet = PhoneIndexRecovery()
        let restored = LibraryIndexSandbox.sampleLibrary()
        let bytes = try sandbox.stageValid(restored, at: sandbox.indexURL)
        var syncs = 0
        library.syncAfterReadingAgain = { [weak library] in
            XCTAssertEqual(library?.maySyncNow, true)
            XCTAssertEqual(library?.library.folderSortSettings, restored.folderSortSettings)
            syncs += 1
        }
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 0, "Rebuild must refuse")
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), bytes)
        XCTAssertEqual(library.indexRecovery?.lastAttempt,
                       .rebuildFailed(reason: LibraryIndexRecoveryError.indexReadableAgain.localizedDescription))
        XCTAssertNil(sheet.result)
        XCTAssertTrue(sheet.isPresented(in: library))
        XCTAssertFalse(library.maySyncNow)

        sheet.choose(.tryAgain, in: library)
        XCTAssertEqual(syncs, 1)
        XCTAssertEqual(sheet.result, .restored(bookCount: library.library.libraryBookCount))
        XCTAssertFalse(library.showIndexRecoveryOptions)
        XCTAssertTrue(sheet.isPresented(in: library), "The result stays readable")
        sheet.dismiss(in: library)
        XCTAssertFalse(sheet.isPresented(in: library))
    }

    /// On an iPhone, nobody can reach the app's own folder. The sheet there names the files without their long paths,
    /// which VoiceOver would read in full, and advises nothing that only a Mac allows. The Mac's words keep the paths.
    func testTheWordsFitTheDevice() {
        let folder = "/Users/reader/.TextMouth"
        let index = URL(fileURLWithPath: "\(folder)/library.json")
        let copy = URL(fileURLWithPath: "\(folder)/library.json.unreadable-20260921T141320Z")
        let refused = LibraryIndexRecoveryError.couldNotPreserve(index)

        XCTAssertEqual(LibraryIndexRecoveryText.tryAgain(isPhone: true),
                       "Reads the file again. Use this after updating TextMouth to the version that saved the file.")
        XCTAssertEqual(refused.description(isPhone: true),
                       "TextMouth could not save a copy of library.json, so it left that file unchanged. "
                           + "Free some space on this iPhone, then try again.")
        XCTAssertTrue(LibraryIndexRecoveryText.tryAgain(isPhone: false).contains("from a backup, fixing its permissions"))
        XCTAssertEqual(refused.description(isPhone: false),
                       "TextMouth could not save a copy of \(folder)/library.json, so it left that file unchanged. "
                           + "Make sure its folder can be written to, then try again.")

        // What this device says takes its own side of each.
        let sentences = [
            LibraryIndexRecoveryText.rebuild(savedCopy: copy),
            LibraryIndexRecoveryOutcome.rebuilt(bookCount: 2, preservedCopy: copy).message,
            refused.localizedDescription,
        ]
        for sentence in sentences {
            XCTAssertEqual(sentence.contains(folder), !ThisDevice.isPhone, sentence)
            XCTAssertTrue(sentence.contains("library.json"), sentence)
        }
        XCTAssertEqual(LibraryIndexRecoveryText.tryAgain(), LibraryIndexRecoveryText.tryAgain(isPhone: ThisDevice.isPhone))
    }

    /// A genuinely absent file is distinct from a file we cannot open.
    /// As on the Mac, a retry can now save the provisional arrangement.
    func testRetryAfterRemovalKeepsTheTemporaryList() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        let copy = try XCTUnwrap(library.indexRecovery?.failure.quarantineURL)
        let list = ReadingList(continuation: .playBookAbove, skipsFinished: false)
        library.library.readingList = list
        try FileManager.default.removeItem(at: sandbox.indexURL)
        if FileManager.default.fileExists(atPath: sandbox.legacyURL.path) {
            try FileManager.default.removeItem(at: sandbox.legacyURL)
        }
        var sheet = PhoneIndexRecovery()
        var syncs = 0
        library.syncAfterReadingAgain = { syncs += 1 }
        sheet.choose(.tryAgain, in: library)
        XCTAssertEqual(syncs, 1)
        XCTAssertEqual(sheet.result, .savedProvisionalLibrary(
            bookCount: library.library.libraryBookCount, preservedCopy: copy, notKept: [.readingList, .sortSettings]
        ))
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(LibraryPersistenceService.load().library?.readingList, list)
    }

    /// Rebuild uses the arrangement the Mac salvages, including the order
    /// and options of the Reading List, the folders' IDs and unknown
    /// top-level sections.
    /// The copy must protect the bytes present at the time of replacement.
    func testRebuildKeepsTheArrangementAndBothCopies() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        var original = LibraryIndexSandbox.sampleLibrary()
        original.readingList = ReadingList(bookIDs: original.books.reversed().map(\.id),
                                           continuation: .playBookAbove, skipsFinished: false)
        original.unknownKeys = .init(["future": .string("keep")])
        let first = try sandbox.stage(.unreadableLayout, of: original, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        let initialCopy = try XCTUnwrap(library.indexRecovery?.failure.quarantineURL)
        let second = try sandbox.stage(.truncated, at: sandbox.indexURL)
        var sheet = PhoneIndexRecovery()
        var syncs = 0
        library.syncAfterReadingAgain = { [weak library] in
            XCTAssertFalse(LibraryPersistenceService.areIndexWritesSuspended)
            XCTAssertEqual(library?.maySyncNow, true)
            syncs += 1
        }
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 1)
        guard case let .rebuilt(_, copy, lost)? = sheet.result else { return XCTFail("Expected a rebuild") }
        XCTAssertEqual(lost, [])
        XCTAssertEqual(try Data(contentsOf: initialCopy), first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), second)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.readingList, original.readingList)
        XCTAssertEqual(written.folderSortSettings, original.folderSortSettings)
        XCTAssertTrue(Set(written.folders.map(\.id)).isSuperset(of: original.folders.map(\.id)), "a feed has lost its folder")
        XCTAssertEqual(written.unknownKeys, original.unknownKeys)
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 1, "A second tap must not repeat recovery")
    }
}
