import XCTest
@testable import TextMouth

/// When the library index cannot be read, folder rows are rebuilt from the
/// folders on disk, so books stay reachable from the Folders view and Rebuild
/// Library Index keeps the folder structure the disk still records (TODO S01).
/// Every test works inside a disposable temporary library directory.
final class LibraryFolderAdoptionTests: XCTestCase {
    private var root: URL!
    private var libraryDirectory: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextMouthFolderAdoption-\(UUID().uuidString)", isDirectory: true)
        libraryDirectory = root.appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Folder directories become rows, parents before children, while
    /// packages, their contents, hidden staging directories, and paths deeper
    /// than a folder row can be are left out.
    func testFolderDirectoriesBecomeRowsParentsFirst() throws {
        try makeDirectories([
            "Fiction/Space Opera/Voyage.tmb/cachedAudio",
            "Empty Shelf",
            "Deep/A/B/C/D",
            ".import-staging.tmb",
            "Fiction/.textmouth-rename-staging"
        ])
        try Data("not a folder".utf8).write(to: libraryDirectory.appendingPathComponent("Fiction/notes.txt"))
        var library = Library()

        let added = FileImportService.adoptLibraryFolders(library: &library, libraryDirectory: libraryDirectory)

        let expected: Set<String> = [
            "Fiction", "Fiction/Space Opera", "Empty Shelf", "Deep", "Deep/A", "Deep/A/B", "Deep/A/B/C"
        ]
        XCTAssertEqual(Set(library.folders.map(\.fullPath)), expected)
        XCTAssertEqual(added, expected.count)
        var earlierPaths: Set<String> = [""]
        for folder in library.folders {
            XCTAssertTrue(earlierPaths.contains(folder.parentPath), "\(folder.fullPath) precedes its parent")
            earlierPaths.insert(folder.fullPath)
        }
    }

    /// A folder a book lives in gets a row, with its ancestors, even without
    /// a directory of its own.
    func testFoldersNamedByBooksGetRowsWithTheirAncestors() {
        var library = Library(books: [
            Book(title: "Nested", format: .txt, filePath: "/nonexistent/nested.txt",
                 md5Hash: "nested", folderPath: "Archive/Letters")
        ])

        FileImportService.adoptLibraryFolders(library: &library, libraryDirectory: libraryDirectory)

        XCTAssertEqual(library.folders.map(\.fullPath), ["Archive", "Archive/Letters"])
    }

    /// Left to the folders books name, as the startup repair of a library
    /// whose index records its folders asks, a book's folder gets a row with
    /// its ancestors, while the folder directories no book is in, at the top
    /// of the library or below the book's folder, stay out.
    func testOnlyTheFoldersBooksNameGetRowsWhenTheFoldersOnDiskDoNotCount() throws {
        try makeDirectories(["Deleted Shelf", "Archive/Letters/Drafts"])
        var library = Library(books: [
            Book(title: "Nested", format: .txt, filePath: "/nonexistent/nested.txt",
                 md5Hash: "nested", folderPath: "Archive/Letters")
        ])

        let added = FileImportService.adoptLibraryFolders(
            library: &library,
            libraryDirectory: libraryDirectory,
            includingFoldersOnDisk: false
        )

        XCTAssertEqual(library.folders.map(\.fullPath), ["Archive", "Archive/Letters"])
        XCTAssertEqual(added, 2)
    }

    /// Existing rows keep their identity, and a second run adds nothing.
    func testExistingRowsAreKeptAndASecondRunAddsNothing() throws {
        try makeDirectories(["Fiction/Space Opera"])
        let existing = BookFolder(name: "Fiction")
        var library = Library(folders: [existing])

        XCTAssertEqual(
            FileImportService.adoptLibraryFolders(library: &library, libraryDirectory: libraryDirectory),
            1
        )
        XCTAssertEqual(library.folders.first?.id, existing.id)
        XCTAssertEqual(library.folders.map(\.fullPath), ["Fiction", "Fiction/Space Opera"])
        XCTAssertEqual(
            FileImportService.adoptLibraryFolders(library: &library, libraryDirectory: libraryDirectory),
            0
        )
    }

    /// The folders made for feeds that were added while library.json couldn't be saved are listed again at the next
    /// launch, each with its groups and the ID its feed knows it by: the two of one title in the order they were added.
    /// Another folder in no list, as a deleted one can leave it, stays out, and a feed whose folder is gone has none (B381).
    func testTheFoldersMadeForUnsavedFeedsAreListedAgain() throws {
        try makeDirectories(["Deleted Shelf", "Radio/Local/Atlas", "Radio/Atlas 2", "Harbour News", "Harbour News/Atlas 3"])
        let radio = BookFolder(name: "Radio")
        var library = Library(folders: [radio])
        /// A feed titled `title`, added `minutes` after the first.
        func feed(_ title: String, _ minutes: Double, in folderID: UUID = UUID()) -> Feed {
            var feed = Feed(
                feedURL: URL(fileURLWithPath: "/\(title)-\(minutes).xml"), folderID: folderID,
                subscribedDate: Date(timeIntervalSince1970: minutes * 60)
            )
            feed.title = title
            return feed
        }
        let second = feed("Atlas", 5), first = feed("Atlas", 0), gone = feed("Nowhere", 2), news = feed("Harbour News", 3)
        // Added to the folder of another new feed, and to one that is in the list.
        let guest = feed("Guest", 4, in: news.folderID), settled = feed("Deleted Shelf", 1, in: radio.id)

        let found = FileImportService.adoptFolders(
            madeFor: [second, first, gone, news, guest, settled].map { FeedRecord(feed: $0) },
            library: &library, libraryDirectory: libraryDirectory
        )

        XCTAssertEqual(found, 3)
        XCTAssertEqual(library.folders.map(\.fullPath), ["Radio", "Radio/Local", "Radio/Local/Atlas", "Harbour News", "Radio/Atlas 2"])
        XCTAssertEqual(library.folders.first?.id, radio.id)
        XCTAssertEqual(library.folders.dropFirst(2).map(\.id), [first, news, second].map(\.folderID))
    }

    /// The records and library save independently. Whatever the order of
    /// additions, title edits, failed index saves and reloads, each feed
    /// keeps the folder made for it, including an already adopted row.
    func testFeedRecordsDistinguishTheSameTitleInDifferentGroups() throws {
        let groups = ["One", "Two", "Three", "Four"]
        try makeDirectories(groups.map { $0 + "/Bulletin" })
        let address = try XCTUnwrap(URL(string: "https://example.org/bulletin"))
        for seed in 1...40 {
            var random = SyncSeededGenerator(seed: UInt64(seed))
            var saved = Library(), records: [FeedRecord] = [], expected: [String: UUID] = [:]
            for group in groups.shuffled(using: &random) {
                let path = group + "/Bulletin"
                let feed = Feed(feedURL: address, folderID: UUID(), subscribedDate: Date(timeIntervalSince1970: 10))
                var record = FeedRecord(feed: feed)
                record.createdFolder = .init(id: feed.folderID, path: path, time: 10.75)
                record.feed.title = Bool.random(using: &random) ? "Bulletin" : "Changed"
                let bytes = try FeedRecordCoding.encoder().encode(record)
                records.append(try FeedRecordCoding.decoder().decode(FeedRecord.self, from: bytes))
                expected[path] = feed.folderID
                var loaded = saved
                let adopted = Bool.random(using: &random)
                    ? FileImportService.adoptLibraryFolders(library: &loaded, libraryDirectory: libraryDirectory) : 0
                let temporary = Set(loaded.folders.suffix(adopted).map(\.id))
                let ready = records.shuffled(using: &random)
                _ = FileImportService.adoptFolders(madeFor: ready, library: &loaded, adopted: temporary, libraryDirectory: libraryDirectory)
                for (name, id) in expected {
                    XCTAssertEqual(loaded.folders.filter { $0.fullPath == name }.map(\.id), [id], "seed \(seed), \(name)")
                }
                // Only folders created so far exist at the time of this save.
                loaded.folders.removeAll { $0.name == "Bulletin" && expected[$0.fullPath] == nil }
                if Bool.random(using: &random) { saved = loaded }
            }
        }
    }

    /// Two records may have the same second of subscription. Listing a
    /// child's parents first must leave their IDs available to their feeds.
    func testNestedFeedFoldersWhenTheChildRecordLoadsFirst() throws {
        let paths = ["Group/Bulletin/Junior", "Group/Bulletin"]
        try makeDirectories(paths)
        let records = paths.map { path in
            let feed = Feed(feedURL: URL(fileURLWithPath: "/feed"), folderID: UUID(), subscribedDate: Date(timeIntervalSince1970: 10))
            var record = FeedRecord(feed: feed)
            record.createdFolder = .init(id: feed.folderID, path: path, time: 10.75)
            return record
        }
        var library = Library()
        XCTAssertEqual(FileImportService.adoptFolders(madeFor: records, library: &library, libraryDirectory: libraryDirectory), 2)
        for (path, record) in zip(paths, records) {
            XCTAssertEqual(library.folders.filter { $0.fullPath == path }.map(\.id), [record.feed.folderID])
        }
    }

    /// A matching title alone cannot choose between groups or replace an
    /// existing folder's ID, even when a stale record names the exact path.
    func testAmbiguousAndAlreadyOwnedFoldersStayAsTheyAre() throws {
        try makeDirectories(["One/Bulletin", "Two/Bulletin"])
        var feed = Feed(feedURL: URL(fileURLWithPath: "/feed"), folderID: UUID(), subscribedDate: Date())
        feed.title = "Bulletin"
        var record = FeedRecord(feed: feed)
        var library = Library()
        XCTAssertEqual(FileImportService.adoptFolders(madeFor: [record], library: &library, libraryDirectory: libraryDirectory), 0)
        FileImportService.adoptLibraryFolders(library: &library, libraryDirectory: libraryDirectory)
        let before = library.folders
        record.createdFolder = .init(id: feed.folderID, path: "Two/Bulletin", time: 1)
        XCTAssertEqual(FileImportService.adoptFolders(madeFor: [record], library: &library, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(library.folders, before)
    }

    /// A folder that a stopped respelling left hidden gets its own name back,
    /// at the top of the library and inside another folder (FU87). Where a
    /// folder of the name is there again, both stay, and the debug log says so.
    func testAFolderHiddenByAStoppedRespellingGetsItsNameBack() throws {
        let taken = "Shelf \(UUID().uuidString)"
        try makeDirectories([
            ".textmouth-rename-Fiction/Voyage.tmb", "Essays/.textmouth-rename-Old Letters/Note.tmb",
            ".textmouth-rename-\(taken)/First.tmb", "\(taken)/Second.tmb"
        ])

        TextMouthPaths.undoStoppedRespellings(in: ["", "Essays", "Missing"], libraryDirectory: libraryDirectory)

        XCTAssertEqual(
            try FileManager.default.subpathsOfDirectory(atPath: libraryDirectory.path).filter { $0.hasSuffix(".tmb") }.sorted(),
            [".textmouth-rename-\(taken)/First.tmb", "Essays/Old Letters/Note.tmb", "Fiction/Voyage.tmb", "\(taken)/Second.tmb"]
        )
        XCTAssertEqual(debugLogLines(containing: taken).filter { $0.contains("FOLDER_NAME_NOT_RESTORED") }.count, 1)
    }

    /// Creates each relative directory path under the library directory.
    private func makeDirectories(_ relativePaths: [String]) throws {
        for path in relativePaths {
            try FileManager.default.createDirectory(
                at: libraryDirectory.appendingPathComponent(path, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
    }
}
