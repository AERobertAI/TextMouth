import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Use the host's test sandbox on both platforms. Even a failed test must put
/// back the old index and journal and remove only its own packages.
final class TemporaryLibraryTests: XCTestCase {
    private typealias Writer = LibraryPersistenceService
    private lazy var sync = SyncLocalFiles(dataDirectory: TextMouthPaths.root, storeID: UUID())
    private var sandbox: LibraryIndexSandbox?
    private var listener = Library()
    private var folders: [URL] = []

    /// Two real packages and a nonempty baseline make leaks and lost files visible.
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(TextMouthRuntime.current.isHostedTest)
        sandbox = try LibraryIndexSandbox.capture()
        listener = LibraryIndexSandbox.sampleLibrary()
        let first = try XCTUnwrap(listener.books.first)
        try TextMouthPaths.ensureLibrarySubfolder(first.folderPath)
        folders.append(first.tmbDirectory.deletingLastPathComponent())
        for index in listener.books.indices {
            let package = listener.books[index].tmbDirectory
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            let file = package.appendingPathComponent(listener.books[index].bookFileURL.lastPathComponent)
            listener.books[index].filePath = file.path
            try Data("From the library".utf8).write(to: file)
            try listener.books[index].saveBookInfoThrowing()
        }
        XCTAssertTrue(Writer.saveAndWait(listener))
        folders.append(sync.root)
        try sync.saveBaseline(.of(listener, contents: [:]))
        let journal = ["books": [UUID()]]
        try JSONEncoder().encode(journal).write(to: TextMouthPaths.readingCheckpointsFile)
    }

    /// Drain any mistaken shared saves before removing the test folders.
    override func tearDownWithError() throws {
        sandbox?.restore()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        try super.tearDownWithError()
    }

    /// Keep the same ID and original path as a real book to catch ID-only lookups.
    private func privateBook() throws -> Book {
        let home = try LibraryHome.temporary()
        folders.append(try XCTUnwrap(home.directory))
        let source = try XCTUnwrap(listener.books.first)
        let book = Book(
            id: source.id, title: "Private", format: .txt, filePath: source.filePath,
            md5Hash: source.md5Hash, folderPath: source.folderPath, tmbDirectoryName: source.tmbDirectoryName, home: home
        )
        XCTAssertNotEqual(book.bookFileURL, source.bookFileURL)
        try Data("From the temporary reader".utf8).write(to: book.bookFileURL, options: .withoutOverwriting)
        return book
    }

    /// Run `body` while nothing `home` is given to save is written yet.
    @MainActor
    private func holdingWrites(of home: LibraryHome, while body: () throws -> Void) rethrows {
        let gate = DispatchSemaphore(value: 0)
        home.writes.async { _ = gate.wait(timeout: .now() + 20) }
        defer { gate.signal() }
        try body()
    }

    /// Compare bytes, including any file added to or removed from a package.
    private func snapshot() throws -> [String: Data] {
        var files = [TextMouthPaths.libraryIndexFile, TextMouthPaths.readingCheckpointsFile, sync.baselineURL]
        let shelf = try XCTUnwrap(listener.books.first).tmbDirectory.deletingLastPathComponent()
        for name in try FileManager.default.subpathsOfDirectory(atPath: shelf.path) {
            let file = shelf.appendingPathComponent(name)
            if !file.isFolder { files.append(file) }
        }
        var bytes: [String: Data] = [:]
        for file in files { bytes[file.path] = try Data(contentsOf: file) }
        return bytes
    }

    /// Backup exclusion and owner-only access are conditions of opening a home.
    func testHomeIsLocalAndPrivateOrCreationFails() throws {
        let book = try privateBook()
        let directory = try XCTUnwrap(book.home.directory)
        let files = FileManager.default
        for url in [directory.deletingLastPathComponent(), directory, book.tmbDirectory] {
            let attributes = try files.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, 0o700)
            XCTAssertEqual(attributes[.ownerAccountID] as? NSNumber, NSNumber(value: geteuid()))
        }
        XCTAssertTrue(directory.path.hasPrefix(MachineLocalPaths.temporaryBooks.path + "/"))
        XCTAssertFalse(files.isUbiquitousItem(at: directory))
        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey, .volumeIsLocalKey])
        XCTAssertEqual(values.volumeIsLocal, true)
        XCTAssertEqual(values.isExcludedFromBackup, true)
        // A folder that others could enter, as an earlier copy can leave it, is closed again and serves the next book.
        let parent = MachineLocalPaths.temporaryBooks
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
        let next = try LibraryHome.temporary()
        folders.append(try XCTUnwrap(next.directory))
        XCTAssertEqual(try files.attributesOfItem(atPath: parent.path)[.posixPermissions] as? NSNumber, 0o700)
        // Whatever is made there later stays out of backups too.
        let folder = try URL(fileURLWithPath: parent.path, isDirectory: true).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(folder.isExcludedFromBackup, true)
        var refused: URL?
        XCTAssertThrowsError(try LibraryHome.temporary { url in
            refused = url
            throw CocoaError(.fileWriteNoPermission)
        })
        XCTAssertFalse(files.fileExists(atPath: try XCTUnwrap(refused).path))
        // A successful exclusion does not excuse a folder others can enter.
        XCTAssertThrowsError(try LibraryHome.temporary { url in
            refused = url
            var destination = url
            var settings = URLResourceValues()
            settings.isExcludedFromBackup = true
            try destination.setResourceValues(settings)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        })
        XCTAssertFalse(files.fileExists(atPath: try XCTUnwrap(refused).path))
    }

    /// Changing a copy or supplying the listener's root cannot relocate the source.
    func testPackageAndSourceTravelWithTheRow() throws {
        let before = try snapshot()
        let original = try privateBook()
        let real = try XCTUnwrap(listener.books.first)
        let package = try XCTUnwrap(original.home.package)
        var copy = original
        copy.title = "Copy"
        copy.fileLocation = real.fileLocation
        copy.filePath = "../../outside.txt"
        XCTAssertEqual(copy.home, original.home)
        XCTAssertEqual(copy.tmbDirectory, package)
        XCTAssertEqual(copy.fileLocation.packageDirectory(inDataDirectory: TextMouthPaths.root), package)
        XCTAssertEqual(BookPackage(copy).url, package)
        XCTAssertEqual(copy.bookFileURL, package.appendingPathComponent("outside.txt"))
        XCTAssertEqual(original.bookFileURL.deletingLastPathComponent().path, package.path)
        for url in [
            TextMouthPaths.bookInfoPath(in: copy.tmbDirectory), TextMouthPaths.contentIndexPath(in: copy.tmbDirectory),
            TextMouthPaths.contentMarkdownPath(in: copy.tmbDirectory), TextMouthPaths.transcriptPath(in: copy.tmbDirectory),
            TextMouthPaths.pictureDescriptionsPath(in: copy.tmbDirectory), TextMouthPaths.cachedAudioDir(in: copy.tmbDirectory),
        ] {
            XCTAssertTrue(url.path.hasPrefix(package.path + "/"))
        }
        XCTAssertThrowsError(try copy.saveBookInfoThrowing(inPackageAt: real.tmbDirectory))
        try original.saveBookInfoThrowing()
        XCTAssertEqual(try BookInfo.load(from: package).metadata.title, original.title)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Rebuilding a row from the package and changing its ID both make a new
    /// Book. Neither step may detach the row from its private writer.
    func testAnImportedRecordAndANewIDStillOwnTheirHome() throws {
        let before = try snapshot()
        let original = try privateBook()
        try original.saveBookInfoThrowing()
        let restored = FileImportService.bookFromPackageInfo(
            try BookInfo.load(from: original.tmbDirectory), packageURL: original.tmbDirectory,
            folderPath: "", tmbName: original.tmbDirectoryName, home: original.home
        )
        let renamed = restored.withID(UUID())
        XCTAssertNotEqual(renamed.id, original.id)
        XCTAssertEqual(renamed.home, original.home)
        XCTAssertEqual(renamed.bookFileURL, original.bookFileURL)
        XCTAssertEqual(renamed.tmbDirectory, original.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.checkedPackage(of: original))
        var stripped = Library(books: [renamed])
        stripped.books.removeAll()
        XCTAssertFalse(Writer.saveAndWait(stripped))
        Writer.saveBookInfo(for: renamed)
        // Even if a caller forgets the argument, a source in our private
        // folder must not give it permission to overwrite the real package.
        let real = try XCTUnwrap(listener.books.first)
        let missingOwner = Book(
            record: try BookInfo.load(from: original.tmbDirectory), filePath: original.filePath,
            folderPath: real.folderPath, tmbDirectoryName: real.tmbDirectoryName
        )
        XCTAssertFalse(Writer.saveAndWait(Library(books: [missingOwner])))
        Writer.saveBookInfo(for: missingOwner)
        XCTAssertThrowsError(try missingOwner.saveBookInfoThrowing())
        Writer.flushPendingSave()
        XCTAssertEqual(try BookInfo.load(from: original.tmbDirectory).metadata.bookID, original.id)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Put sentinels in the ordinary caches. Removing plain copies of the
    /// private book must leave all of them intact despite identical IDs.
    func testCachesAndTheirCleanupBelongToOneHome() throws {
        let book = try privateBook()
        let real = try XCTUnwrap(listener.books.first)
        let home = book.home
        let directory = try XCTUnwrap(home.directory)
        let shared = [
            ReadingTextCache.shared.url(for: real.id), FormattedDocumentMapCache.shared.url(for: real.id),
            TranscriptAudioSecondLook(for: real).memory, HeldTextReadings.file(of: real.id),
        ]
        let local = [
            home.readingTexts().url(for: book.id), home.documentMaps().url(for: book.id),
            TranscriptAudioSecondLook(for: book).memory, HeldTextReadings.file(of: book.id, home: home),
        ]
        let files = FileManager.default
        let marker = Data("Listener".utf8)
        for (usual, own) in zip(shared, local) {
            XCTAssertTrue(own.path.hasPrefix(directory.path + "/"))
            XCTAssertNotEqual(own, usual)
            try files.createDirectory(at: usual.deletingLastPathComponent(), withIntermediateDirectories: true)
            try marker.write(to: usual, options: .withoutOverwriting)
            folders.append(usual)
            try files.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("Private".utf8).write(to: own, options: .withoutOverwriting)
        }
        let held = HeldTextReading(
            bookID: book.id, sourceDigest: "one", textDigest: "two", pagesWithLess: 1, pageCount: 2,
            whole: "All pages", better: "New page"
        )
        try HeldTextReadings.keep(held, home: home)
        XCTAssertEqual(HeldTextReadings.reading(of: book.id, home: home), held)
        HeldTextReadings.remove(book.id, home: home)
        BookProtection.discardPlainCopies(of: [book.id], home: home)
        XCTAssertFalse(files.fileExists(atPath: home.readingTexts().url(for: book.id).path))
        XCTAssertFalse(files.fileExists(atPath: home.documentMaps().url(for: book.id).path))
        for file in shared { XCTAssertEqual(try Data(contentsOf: file), marker) }
        // Each book is asked about by its own file, whichever of them is listed first.
        try HeldTextReadings.keep(held)
        try HeldTextReadings.keep(held, home: home)
        XCTAssertEqual(HeldTextReadings.question(about: [book, real], access: .live)?.scans.map(\.home), [home, .shared])
        let value = Library(books: [book], home: home)
        XCTAssertTrue(LibrarySearchSelection.books(in: value, request: .wholeLibrary).isEmpty)
    }

    /// Follow actual paths returned by the reader, editors and recovery journals.
    func testWorkingCopiesOldTextPicturesAndAudioUseTheSameHome() throws {
        let book = try privateBook()
        let home = book.home
        let directory = try XCTUnwrap(home.directory)
        let copy = try XCTUnwrap(ReaderWorkingCopies.shared.makeCopy(of: BookPackage(book), isDataless: { _ in false }).copy)
        defer { try? copy.remove() }
        let snapshot = try XCTUnwrap(BookTextEditSessions.keepOldText(Data("Old".utf8), of: book))
        defer { snapshot.discard() }
        let journal = try RereadJournal.begin(
            for: book, text: PackageFileBeforeInstall(MarkdownCacheService.cacheURL(for: book)),
            index: PackageFileBeforeInstall(TextMouthPaths.contentIndexPath(in: book.tmbDirectory)), batchDigest: "new"
        )
        defer { journal.finish() }
        let scratch = try AudioEditScratch.folder(for: book.id, home: home)
        let clip = AudioEditCaches.newClipFolder(home: home)
        defer { AudioEditCaches.endClipFolder(clip) }
        let pictures = try XCTUnwrap(BookExportPictureSource(book))
        let place = AudioBookPlace(book: book)
        for url in [copy.root, snapshot.folder, journal.folder, scratch, clip, try XCTUnwrap(pictures.package), place.package] {
            XCTAssertTrue(url.path.hasPrefix(directory.path + "/"), url.lastPathComponent)
        }
        XCTAssertEqual(place.package, book.tmbDirectory)
        XCTAssertEqual(pictures.file, book.bookFileURL)
        AudioEditScratch.remove(for: book.id, home: home)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
    }

    /// A stopped conversion of the listener's book is noted by an ID that a private copy can share. Settling the copy
    /// would have forgotten the note, and left the book with two files of each track for good.
    @MainActor
    func testAPrivateBookSettlesNoConversionOfTheListeners() throws {
        let book = try privateBook()
        try book.saveBookInfoThrowing()
        let note = try XCTUnwrap(AudioConversionJournal.begin(for: book.id, [], in: book.tmbDirectory)).url
        folders.append(note)
        let model = LibraryViewModel(home: book.home)
        model.library.books.append(book)
        model.settleStoppedConversions(ofBook: book.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: note.path))
    }

    /// The launch's passes settle what a stop left behind, and clear what no book of their library needs. A private model
    /// lists none of the listener's books, or one with the same ID, and leaves alone what waits for them.
    @MainActor
    func testAPrivateModelLeavesWhatWaitsForTheListenersBooks() async throws {
        let book = try privateBook(), real = try XCTUnwrap(listener.books.first)
        try book.saveBookInfoThrowing()
        let journal = try RereadJournal.begin(
            for: real, text: PackageFileBeforeInstall(MarkdownCacheService.cacheURL(for: real)),
            index: PackageFileBeforeInstall(TextMouthPaths.contentIndexPath(in: real.tmbDirectory)), batchDigest: "new"
        )
        let edited = try XCTUnwrap(BookTextEditSessions.keepOldText(Data("Old".utf8), of: real))
        let rebuilt = try PlaceSnapshot.keep(text: Data("Old".utf8), record: edited.record)
        try HeldTextReadings.keep(HeldTextReading(
            bookID: real.id, sourceDigest: "one", textDigest: "two", pagesWithLess: 1, pageCount: 2, whole: "All", better: "Better"
        ))
        let waiting = [journal.folder, edited.folder, rebuilt.folder, HeldTextReadings.file(of: real.id)]
        folders += waiting
        // The app has ended since, so nothing is in use any more.
        RereadJournal.forgetJournalsInUse()
        PlaceSnapshot.forgetCopiesInUse()
        let model = LibraryViewModel(home: book.home)
        model.library.books.append(book)
        XCTAssertEqual(model.settleStoppedRereads(), [])
        model.library = Library()
        let ended = expectation(description: "The passes have ended")
        ended.assertForOverFulfill = false
        model.finishLeftoverPlaceMoves { model.extractMissingContentCaches { ended.fulfill() } }
        await fulfillment(of: [ended], timeout: 10)
        for url in waiting { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent) }
    }

    #if os(iOS)
    /// The phone's two book editors use the same private queue on reopening.
    @MainActor
    func testPhoneDraftsStayWithTheBook() async throws {
        let book = try privateBook()
        let folder = try XCTUnwrap(book.home.directory)
        let drafts = PhoneFileEditorDrafts.shared.forHome(book.home)
        for kind in [PhoneFileEditorDocument.Kind.bookText(book.id), .manifest(book.id)] {
            XCTAssertTrue(drafts.textURL(for: kind).path.hasPrefix(folder.path + "/"))
            drafts.keep("Private", openedDigest: "old", for: kind)
            let restored = await PhoneFileEditorDrafts.shared.forHome(book.home).draft(for: kind)
            XCTAssertEqual(restored?.text, "Private")
            let shared = await PhoneFileEditorDrafts.shared.draft(for: kind)
            XCTAssertNil(shared)
        }
    }
    #endif

    /// A second model gets ordinary reading, editing and close calls, with a
    /// listener's model holding the very same ID throughout. None of them asks
    /// the shared writer, which would refuse, and stop a debug build.
    @MainActor
    func testReadingAndClosingOnlyChangeThePrivateRecord() throws {
        let real = LibraryViewModel(initializeServices: false)
        real.library = listener
        let book = try privateBook()
        let before = try snapshot(), refusal = "Refused private data", refused = debugLogLines(containing: refusal).count
        let model = LibraryViewModel(home: book.home)
        XCTAssertFalse(model.runsBackgroundWork)
        XCTAssertNil(model.recentlyDeleted)
        model.library.books.append(book)
        let config = makeConfigService(fileURL: try XCTUnwrap(book.home.directory).appendingPathComponent("test.json"))
        let last = config.config.lastOpenedBookID
        model.registerOpenBook(book.id, config: config)
        model.save()
        try book.home.waitForSaves()
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.title, book.title)
        let index = BookContentIndex.build(fromChapters: [Chapter(title: "Opening", text: "Some text")], format: .txt)
        model.updateContentIndex(bookID: book.id, index: index)
        model.persistReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 47))
        try book.home.waitForSaves()
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.readingPosition?.characterOffset, 47)
        // The reader finds the words of a place saved without them as it opens the book.
        var found = CapturedPlaceAnchors()
        let words = TextAnchor(before: "Some ", after: "text", fraction: 0.5)
        found.position = CapturedPlaceAnchors.Placed(place: TextPlace(chapter: 0, offset: 47), anchor: words)
        XCTAssertEqual(model.adoptCapturedAnchors([book.id: found]), [book.id: found])
        XCTAssertTrue(model.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 47, label: "Return"))
        model.updateBook(id: book.id) { $0.title = "Changed" }
        model.unregisterOpenBook(book.id)
        try book.home.waitForSaves()
        Writer.flushPendingSave()
        let stored = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(stored.metadata.title, "Changed")
        XCTAssertEqual(stored.contentIndex, index)
        XCTAssertEqual(stored.bookmarks.map(\.label), ["Return"])
        XCTAssertEqual(stored.state.readingPosition?.characterOffset, 47)
        XCTAssertEqual(stored.state.readingPosition?.anchor, words)
        XCTAssertEqual(debugLogLines(containing: refusal).count, refused)
        XCTAssertEqual(config.config.lastOpenedBookID, last)
        XCTAssertEqual(real.library, listener)
        XCTAssertEqual(try snapshot(), before)
    }

    /// The private writer follows the same rule for a password wrapper as the
    /// shared writer. The reader can recover the words but the record cannot.
    @MainActor
    func testProtectedRecordOmitsWordsAndKeepsTheNoteSealed() throws {
        let before = try snapshot()
        let home = try LibraryHome.temporary()
        folders.append(try XCTUnwrap(home.directory))
        let id = UUID()
        let book = Book(
            id: id, title: "Wrapped", format: .comic, filePath: SealedFile.libraryName(for: id, format: .txt),
            md5Hash: "private", home: home
        )
        let file = book.bookFileURL
        let password = Secret("test")
        _ = try SealedFile.create(at: file, password: password) { append in try append(Data("Body".utf8)) }
        try UnlockedSources.unlock(fileAt: file, format: .comic, password: password)
        defer {
            UnlockedSources.release(file)
            ProtectionDetector.forget(file)
        }
        XCTAssertTrue(book.isKnownWrapper)
        XCTAssertEqual(SealedText.package(of: book), book.tmbDirectory)
        XCTAssertFalse(ProtectionDetector.canRememberOnDisk(file.standardizedFileURL.path))
        XCTAssertTrue(ProtectionDetector.canRememberOnDisk(try XCTUnwrap(listener.books.first).filePath))
        let model = LibraryViewModel(home: home)
        model.library.books = [book]
        model.updateBook(id: id) { $0.sourceFilePath = "Name inside the wrapper" }
        let words = "Note for this reading"
        XCTAssertTrue(model.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: words))
        try home.waitForSaves()
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertNil(record.metadata.sourceFilePath)
        XCTAssertTrue(try XCTUnwrap(record.bookmarks.first).hasSealedWords)
        XCTAssertEqual(model.bookmarksForBook(id).first?.label, words)
        XCTAssertNil(try Data(contentsOf: TextMouthPaths.bookInfoPath(in: book.tmbDirectory)).range(of: Data(words.utf8)))
        XCTAssertEqual(try snapshot(), before)
    }

    /// Both the initial value and a reset to a new Library must retain the home.
    @MainActor
    func testAnEmptyPrivateModelCannotSaveOverTheListener() throws {
        let before = try snapshot()
        let home = try LibraryHome.temporary()
        folders.append(try XCTUnwrap(home.directory))
        let model = LibraryViewModel(home: home)
        model.save()
        var seen: [Library] = []
        let observation = model.libraryPublisher.sink { seen.append($0) }
        model.library = Library()
        observation.cancel()
        XCTAssertEqual(seen.map(\.home), [home, home])
        for value in seen { XCTAssertFalse(Writer.saveAndWait(value)) }
        XCTAssertEqual(model.library.home, home)
        XCTAssertFalse(Writer.saveAndWait(model.library))
        model.save()
        model.persistReadingPosition(bookID: UUID(), position: ReadingPosition(characterOffset: 1))
        model.unregisterOpenBook(UUID())
        try home.waitForSaves()
        Writer.flushPendingSave()
        XCTAssertEqual(try snapshot(), before)
    }

    /// Hold the queue until the model is gone. The captured row still owns its
    /// home and must not ask which directory the app uses at execution time.
    @MainActor
    func testQueuedWritesOutliveTheModelAndKeepTheirOrder() throws {
        let before = try snapshot()
        let book = try privateBook()
        holdingWrites(of: book.home) {
            var model: LibraryViewModel? = LibraryViewModel(home: book.home)
            weak let released = model
            model?.library.books.append(book)
            model?.save()
            model?.persistReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 15))
            model?.persistReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 9))
            model = nil
            XCTAssertNil(released)
            XCTAssertNil(book.storedBookInfo())
        }
        try book.home.waitForSaves()
        Writer.flushPendingSave()
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 9)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Two private books with one ID are saved apart, also while the first has to wait. A save that comes once a book's
    /// folder has gone fails, doesn't make the folder again, and takes nothing from the other book.
    @MainActor
    func testTwoPrivateBooksAreSavedAndClosedApart() throws {
        let before = try snapshot()
        let first = try privateBook(), second = try privateBook()
        XCTAssertEqual(first.id, second.id)
        XCTAssertNotEqual(first.home, second.home)
        let models = [first, second].map { book in
            let model = LibraryViewModel(home: book.home)
            model.library.books.append(book)
            return model
        }
        try holdingWrites(of: first.home) {
            for (offset, model) in models.enumerated() {
                model.persistReadingPosition(bookID: first.id, position: ReadingPosition(characterOffset: offset + 1))
            }
            try second.home.waitForSaves()
            XCTAssertNil(first.storedBookInfo())
        }
        try first.home.waitForSaves()
        for (offset, book) in [first, second].enumerated() {
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.readingPosition?.characterOffset, offset + 1)
        }
        let closed = try XCTUnwrap(first.home.directory)
        try FileManager.default.removeItem(at: closed)
        for model in models { model.save() }
        XCTAssertThrowsError(try first.home.waitForSaves())
        XCTAssertFalse(FileManager.default.fileExists(atPath: closed.path))
        try second.home.waitForSaves()
        XCTAssertNotNil(second.storedBookInfo())
        Writer.flushPendingSave()
        XCTAssertEqual(try snapshot(), before)
    }

    /// The shared walk starts elsewhere. Even a caller that passes the private
    /// directory itself or an alias for it cannot adopt or move it.
    @MainActor
    func testRepairRebuildAndMoveLeaveThePrivatePackageAlone() async throws {
        let book = try privateBook()
        try book.saveBookInfoThrowing()
        let directory = try XCTUnwrap(book.home.directory)
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let kept = try Data(contentsOf: record)
        let before = try snapshot()
        let model = LibraryViewModel(home: book.home)
        model.library.books.append(book)
        model.loadLibraryIndex()
        model.reloadLibraryAfterDataDirectoryReturned()
        model.buildProvisionalLibrary()
        model.migrateOldBooksIfNeeded()
        XCTAssertEqual(model.library.books, [book])
        let rebuild = await model.rebuildDirectoryReturningOutcome()
        XCTAssertFalse(rebuild.succeeded)
        let elsewhere = try makeSandboxDirectory("TemporaryMove")
        let target = elsewhere.appendingPathComponent("Moved", isDirectory: true)
        let move = await model.moveDataDirectoryReturningOutcome(to: target)
        XCTAssertFalse(move.succeeded)
        var value = model.library
        XCTAssertThrowsError(try FileImportService.rebuildDirectoryStructure(library: &value))
        XCTAssertFalse(FileImportService.namesManagedPackage(book))
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
        do {
            _ = try FileImportService.migrateBookToTMB(book, removingOriginalWith: nil, copyingWith: { _, _ in
                XCTFail("A private file was offered for migration")
                throw CocoaError(.fileWriteNoPermission)
            })
            XCTFail("Migrated a private book")
        } catch DataDirectoryMigrationError.invalidLibrary {}
        XCTAssertEqual(FileImportService.adoptOrphanedTMBPackages(library: &value), 0)
        XCTAssertEqual(FileImportService.relocateMisplacedTMBPackages(library: &value), 0)
        XCTAssertEqual(value.books, [book])
        let root = TextMouthPaths.root
        XCTAssertThrowsError(try DataDirectoryMigrator.prepareMigration(from: root, to: target, library: value))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let alias = elsewhere.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        var other = Library()
        XCTAssertEqual(FileImportService.adoptOrphanedTMBPackages(library: &other, libraryDirectory: alias), 0)
        // Give a walk through the link both a package it might move and
        // an empty folder it might adopt or remove.
        let spare = directory.appendingPathComponent("Spare", isDirectory: true)
        try FileManager.default.createDirectory(at: spare, withIntermediateDirectories: false)
        XCTAssertEqual(FileImportService.adoptLibraryFolders(library: &other, libraryDirectory: alias), 0)
        FileImportService.removeEmptyLibrarySubdirectories(library: other, libraryDirectory: alias) { _ in
            XCTFail("Offered a private folder for removal")
            return false
        }
        var twin = try XCTUnwrap(listener.books.first)
        twin.tmbDirectoryName = book.tmbDirectory.lastPathComponent
        other.books = [twin]
        XCTAssertEqual(FileImportService.relocateMisplacedTMBPackages(library: &other, libraryDirectory: alias), 0)
        let inside = alias.appendingPathComponent("Empty", isDirectory: true)
        XCTAssertThrowsError(try DataDirectoryMigrator.prepareMigration(from: root, to: inside, library: listener))
        let copy = try DataDirectoryCopyPlan(of: root)
        XCTAssertFalse(copy.items.contains { $0.relativePath.contains(directory.lastPathComponent) })
        XCTAssertTrue(copy.items.contains { $0.relativePath.contains(TextMouthPaths.libraryIndexFile.lastPathComponent) })
        Writer.flushPendingSave()
        XCTAssertEqual(try Data(contentsOf: record), kept)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Neither deleting everything in the baseline nor uploading a private
    /// package can be the effect of a misdirected call.
    @MainActor
    func testSyncRejectsPrivateSnapshotsBeforeComparisonAndBackup() async throws {
        let book = try privateBook()
        try book.saveBookInfoThrowing()
        let model = LibraryViewModel(home: book.home)
        model.library.books.append(book)
        XCTAssertFalse(model.maySyncNow)
        XCTAssertTrue(book.staysOffSyncBackup)
        XCTAssertTrue(model.library.libraryBooks.isEmpty)
        XCTAssertTrue(SyncProjection.of(model.library, contents: [:]).values.isEmpty)
        var mixed = listener
        mixed.books.append(book)
        XCTAssertEqual(mixed.libraryBooks, listener.books)
        XCTAssertEqual(SyncProjection.of(mixed, contents: [:]), SyncProjection.of(listener, contents: [:]))
        let identity = SyncDeviceIdentity(name: "Test", platform: "macos", appVersion: "0.6.21", installID: "private-test")
        let engine = try SyncEngine(local: sync, identity: identity)
        try await engine.record(library: listener)
        let recorded = try await engine.record(library: mixed)
        XCTAssertEqual(recorded.recorded + recorded.heldRemovals, 0)
        let before = try snapshot()
        for value in [Library(home: book.home), model.library] {
            do {
                try await engine.record(library: value, readAgain: true)
                XCTFail("Recorded a private snapshot")
            } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteNoPermission) }
            do {
                try await engine.settleLaunch(library: value)
                XCTFail("Settled a private snapshot")
            } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteNoPermission) }
        }
        let drive = SyncTestDrive(root: try makeSandboxDirectory("TemporaryBackup"))
        let folder = SyncFolder(root: drive.root, access: drive)
        let backup = StoreBackup(folder: folder, storeID: UUID(), staging: sync.stagingFolder)
        XCTAssertThrowsError(try StoreBackup.files(of: book.tmbDirectory))
        XCTAssertThrowsError(try backup.back(up: book.tmbDirectory, bookID: book.id))
        do {
            _ = try await backup.sendDamagedFilesAgain(of: book.tmbDirectory, bookID: book.id) { _ in false }
            XCTFail("Offered a private book for a second upload")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadNoPermission) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: drive.root.path).isEmpty)
        XCTAssertEqual(try snapshot(), before)
    }

    /// Exercise the writer directly, without a model to route calls correctly.
    func testSharedWriterRejectsEmptyAndPrivateSnapshots() throws {
        let before = try snapshot()
        let book = try privateBook()
        let real = try XCTUnwrap(listener.books.first)
        // Private rows alone would empty the index, even in a library that says it is the listener's.
        var homeless = Library()
        homeless.books = [book]
        XCTAssertEqual(homeless.home, .shared)
        for value in [Library(home: book.home), Library(books: [book], home: book.home), homeless] {
            Writer.save(value)
            Writer.saveReadingCheckpoint(value, of: book.id)
            Writer.saveAllBookInfos(value)
            XCTAssertFalse(Writer.saveAndWait(value))
            XCTAssertThrowsError(try Writer.encodedIndex(value))
            XCTAssertThrowsError(try Writer.replaceUnreadableIndex(with: value))
        }
        XCTAssertThrowsError(try JSONEncoder().encode(book))
        Writer.saveBookInfo(for: book)
        Writer.saveBookInfo(for: book, asMerged: true)
        Writer.saveBookInfo(for: book, decidingReadingChoices: true)
        let index = BookContentIndex.build(fromChapters: [], format: .txt)
        Writer.saveBookInfo(for: book, contentIndex: index)
        XCTAssertThrowsError(try Writer.retirePackage(of: book))
        XCTAssertThrowsError(try Writer.reinstatePackage(of: book))
        XCTAssertNotNil(Writer.leaveSharedPackage(of: book).recordDeletionError)
        Writer.flushPendingSave()
        // The log must identify the entry point without identifying the book.
        let refusals = debugLogLines(containing: "Refused private data in the shared writer at ")
        XCTAssertTrue(refusals.contains { $0.contains("saveReadingCheckpoint") })
        XCTAssertTrue(refusals.contains { $0.contains("retirePackage") })
        XCTAssertFalse(refusals.contains { $0.contains(book.id.uuidString) || $0.contains(book.filePath) || $0.contains(book.title) })
        XCTAssertNil(book.storedBookInfo())
        XCTAssertNotNil(real.storedBookInfo())
        XCTAssertEqual(try snapshot(), before)
    }

    /// An analysis, moved places and Edit Text's shorter spelling go into the private record, after every save made there
    /// before them and into what it wrote. The listener's book of the same ID keeps its own record, and its change that
    /// waits to be written.
    @MainActor
    func testAnAnalysisGoesIntoThePrivateRecordAlone() throws {
        var real = try XCTUnwrap(listener.books.first)
        let book = try privateBook()
        try book.saveBookInfoThrowing()
        var expected = try snapshot()
        let realRecord = TextMouthPaths.bookInfoPath(in: real.tmbDirectory).path
        expected[realRecord] = nil
        real.title = "The waiting change"
        Writer.saveBookInfo(for: real)

        // What the reader saved meanwhile is still on its way to the disk.
        var row = book
        row.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 9)
        row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 4, label: "Return")]
        book.home.writes.async { Thread.sleep(forTimeInterval: 0.2) }
        book.home.save(Library(books: [row], home: book.home), updating: row)
        /// The fingerprint of a text that holds only `words`.
        func print(of words: String) -> FileFingerprint {
            let bytes = Data(words.utf8)
            return FileFingerprint(
                stamp: FileStamp(byteCount: Int64(bytes.count), modificationTimeNanoseconds: 0),
                digest: FingerprintHasher.md5.digestOfData(bytes)
            )
        }
        var index = BookContentIndex.build(fromChapters: [Chapter(title: "Opening", text: "Some text")], format: .txt)
        let read = TextCacheFingerprint(source: print(of: "source"), cache: print(of: "long"))
        index.textCacheFingerprint = read
        let encoding = TextEncodingRecord(identifier: "windows-1252", source: .chosen)
        let analyzed = try XCTUnwrap(Writer.saveContentAnalysis(
            for: book, index: index, cacheFormatVersion: "1", textEncoding: encoding
        ))
        for found in [analyzed, try stored(book)] {
            XCTAssertEqual(found.readingPosition?.characterOffset, 9)
            XCTAssertEqual(found.bookmarks.map(\.label), ["Return"])
            XCTAssertEqual(found.textCacheFingerprint, read)
            XCTAssertEqual(found.textEncodingRecord, encoding)
            XCTAssertEqual(found.home, book.home)
        }
        XCTAssertEqual(book.storedBookInfo()?.contentIndex, index)

        // A row that knows nothing of the analysis yet takes none of it back.
        book.home.save(Library(books: [row], home: book.home), updating: row)
        let original = analyzed.relocatablePlaces
        var moved = original
        moved.position = ReadingPosition(chapterIndex: 0, characterOffset: 7)
        let moves = MovedPlaces(bookID: book.id, original: original, moved: moved, snapshot: nil)
        XCTAssertEqual(try Writer.saveMovedPlaces(moves, for: book)?.readingPosition?.characterOffset, 7)
        XCTAssertNotNil(try Writer.saveCacheSpelling(print(of: "short"), of: book, replacing: read))
        let last = try stored(book)
        XCTAssertEqual(last.readingPosition?.characterOffset, 7)
        XCTAssertEqual(last.textCacheFingerprint?.cache, print(of: "short"))
        XCTAssertEqual(last.textEncodingRecord, encoding)

        Writer.flushPendingSave()
        XCTAssertEqual(try BookInfo.load(from: real.tmbDirectory).metadata.title, real.title)
        var after = try snapshot()
        after[realRecord] = nil
        XCTAssertEqual(after, expected)
    }

    /// Work that ends after its book has gone finds nowhere to put what it has.
    func testALateAnalysisMakesNoHomeAgain() throws {
        let before = try snapshot(), book = try privateBook()
        try book.saveBookInfoThrowing()
        XCTAssertTrue(book.home.remove())
        let index = BookContentIndex.build(fromChapters: [Chapter(title: "Opening", text: "Some text")], format: .txt)
        XCTAssertThrowsError(try Writer.saveContentAnalysis(for: book, index: index, cacheFormatVersion: nil))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.path))
        XCTAssertEqual(try snapshot(), before)
    }

    /// The row that the record of `book` holds.
    private func stored(_ book: Book) throws -> Book {
        Book(
            record: try BookInfo.load(from: book.tmbDirectory), filePath: book.filePath, folderPath: book.folderPath,
            tmbDirectoryName: book.tmbDirectoryName, home: book.home
        )
    }

    /// Check ownership before a checkpoint hands only a book ID to the writer.
    func testAnUpdateCannotPairAnIndexWithTheOtherHomesBook() throws {
        let before = try snapshot()
        let book = try privateBook()
        var real = try XCTUnwrap(listener.books.first)
        real.title = "A change that must stay in memory"
        book.home.save(Library(books: [book], home: book.home), updating: real)
        XCTAssertThrowsError(try book.home.waitForSaves())
        Writer.flushPendingSave()
        XCTAssertNil(book.storedBookInfo())
        XCTAssertEqual(try snapshot(), before)
        // The listener's library is saved whatever the book beside it is, and its journal never names that book.
        listener.folders.append(BookFolder(name: "Added beside a private book"))
        LibraryHome.shared.save(listener, updating: book, checkpoint: true)
        _ = Writer.indexNumber(in: TextMouthPaths.root)
        let journal = (try? Data(contentsOf: TextMouthPaths.readingCheckpointsFile)) ?? Data()
        XCTAssertNil(journal.range(of: Data(book.id.uuidString.utf8)))
        XCTAssertEqual(try savedIndex().folders.map(\.name), listener.folders.map(\.name))
        XCTAssertNil(book.storedBookInfo())
        XCTAssertEqual(try BookInfo.load(from: real.tmbDirectory).metadata.title, listener.books.first?.title)
    }

    /// The index as the disk holds it once every save that waits is made.
    private func savedIndex() throws -> Library {
        Writer.flushPendingSave()
        return try Writer.decodeIndex(from: Data(contentsOf: TextMouthPaths.libraryIndexFile))
    }

    /// A private row among the listener's own is left out of every file and noted in the log. Their own changes are
    /// saved all the same: they would hear nothing of a refusal. The stray has the ID of their first book.
    @MainActor
    func testAStrayPrivateRowNeverHoldsBackTheListenersSaves() throws {
        var book = try privateBook()
        book.feedLink = FeedBookLink(feedID: UUID(), itemID: "stray")
        let real = LibraryViewModel(initializeServices: false)
        real.library = listener
        real.library.books.insert(book, at: 0)
        XCTAssertEqual(real.library.home, .shared)
        XCTAssertTrue(real.library.feedIndexRows.isEmpty)
        XCTAssertEqual(Library(books: real.library.books).home, .shared)
        let other = try XCTUnwrap(listener.books.last), title = "Renamed beside a stray row"
        let note = "Refused private data in the shared writer at encode", noted = debugLogLines(containing: note).count
        real.updateBook(id: other.id) { $0.title = title }
        XCTAssertEqual(try savedIndex().books.map(\.title), listener.books.dropLast().map(\.title) + [title])
        XCTAssertGreaterThan(debugLogLines(containing: note).count, noted)
        real.persistReadingPosition(bookID: other.id, position: ReadingPosition(characterOffset: 21))
        XCTAssertEqual(try savedIndex().books.last?.readingPosition?.characterOffset, 21)
        XCTAssertEqual(try savedIndex().books.map(\.id), listener.books.map(\.id))
        let record = try BookInfo.load(from: other.tmbDirectory)
        XCTAssertEqual(record.metadata.title, title)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 21)
        XCTAssertNil(book.storedBookInfo())
    }

    /// Nor does a whole private library ever take the place of the listener's.
    @MainActor
    func testAPrivateLibraryNeverReplacesTheListeners() throws {
        let book = try privateBook()
        let real = LibraryViewModel(initializeServices: false)
        real.library = listener
        for value in [Library(books: [book], home: book.home), Library(home: book.home)] {
            real.library = value
            XCTAssertEqual(real.library, listener)
        }
        real.library.folders.append(BookFolder(name: "Added afterward"))
        real.save()
        XCTAssertEqual(try savedIndex().folders.map(\.name), real.library.folders.map(\.name))
        XCTAssertEqual(try savedIndex().books.map(\.id), listener.books.map(\.id))
    }

    /// A private twin of the listener's first book moves nowhere and makes no folder of theirs. Removing it leaves the
    /// password they had remembered for that file.
    @MainActor
    func testAPrivateLibraryChangesNoFolderAndForgetsNoPassword() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let book = try privateBook(), before = try snapshot()
        store.remember(Secret("test"), forBook: book.md5Hash)
        let model = LibraryViewModel(home: book.home)
        model.library.books = [book]
        let folder = "Not for the library \(UUID().uuidString)"
        XCTAssertFalse(model.createFolderReturningOutcome(name: folder, parentPath: "").succeeded)
        let move = await model.moveBooksReturningOutcome([book], toFolder: folder)
        XCTAssertFalse(move.succeeded)
        XCTAssertThrowsError(try model.commitLibraryTransition(model.library, affectedBookIDs: [book.id]))
        XCTAssertEqual(model.library.books, [book])
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.libraryDir.appendingPathComponent(folder).path))
        model.removeDeletedBook(book)
        CredentialStores.waitForWrites()
        XCTAssertNotNil(store.password(forBook: book.md5Hash))
        Writer.flushPendingSave()
        XCTAssertEqual(try snapshot(), before)
    }

    /// No other device has a private book. Book Settings offers no switch that keeps it on all of them, and neither
    /// device's command stamps its ID in the sync, which a book of the listener's may share.
    @MainActor
    func testAPrivateBookIsNeverKeptOnAllDevices() throws {
        let book = try privateBook(), real = try XCTUnwrap(listener.books.first)
        func rows(of book: Book) -> [BookSettingsLayout.Row] {
            BookSettingsLayout(of: book, info: .simple, syncIsOn: true).sections.flatMap(\.rows)
        }
        XCTAssertTrue(rows(of: real).contains(.keptOnAllDevices))
        XCTAssertFalse(rows(of: book).contains(.keptOnAllDevices))
        LibraryCloudCommands.shared.setKeptOnAllDevices(true, [book], from: nil, announcing: false)
        XCTAssertFalse(PhoneKeepOnAllDevices.set(true, book))
        XCTAssertFalse(KeptBooks.shared.isKeptOnAllDevices(book.id))
    }

    /// Only preferences changed by hand can put the data directory in the reserved folder. It is still the listener's
    /// library, whose saves would all be refused unheard, and no private home is made beside it.
    @MainActor
    func testADataDirectoryInTheReservedFolderIsStillTheListeners() {
        /// A row whose file is in `folder` of the reserved one.
        func row(in folder: String) -> Book {
            let file = MachineLocalPaths.temporaryBooks.appendingPathComponent("\(folder)/Library/One.tmb/One.txt")
            return Book(title: "One", format: .txt, filePath: file.path, md5Hash: folder, tmbDirectoryName: "One.tmb")
        }
        XCTAssertFalse(row(in: "Chosen").belongsToSharedLibrary)
        let root = TextMouthPaths.root
        StorageBoundary.shared.publish(root: MachineLocalPaths.temporaryBooks.appendingPathComponent("Chosen", isDirectory: true))
        defer { StorageBoundary.shared.publish(root: root) }
        XCTAssertTrue(row(in: "Chosen").belongsToSharedLibrary)
        XCTAssertFalse(row(in: "Another").belongsToSharedLibrary)
        XCTAssertThrowsError(try LibraryHome.temporary())
    }

    /// Neither an empty index nor a record keyed by the same ID may steal a save.
    func testRefusalDoesNotCancelAPendingRealWrite() throws {
        let book = try privateBook()
        var real = try XCTUnwrap(listener.books.first)
        real.title = "The waiting change"
        listener.books = [real]
        Writer.saveReadingCheckpoint(listener, of: real.id, writingWithin: 600)
        Writer.saveBookInfo(for: real)
        let empty = Library(home: book.home)
        Writer.save(empty)
        Writer.saveReadingCheckpoint(empty, of: UUID())
        Writer.saveBookInfo(for: book)
        Writer.forgetDeletedBook(book)
        XCTAssertFalse(Writer.saveAndWait(empty))
        Writer.flushPendingSave()
        let bytes = try Data(contentsOf: TextMouthPaths.libraryIndexFile)
        XCTAssertEqual(try Writer.decodeIndex(from: bytes).books.first?.title, real.title)
        XCTAssertEqual(try BookInfo.load(from: real.tmbDirectory).metadata.title, real.title)
        XCTAssertNil(book.storedBookInfo())
    }
}
