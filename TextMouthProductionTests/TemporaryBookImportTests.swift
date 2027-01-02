import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// The import of a file or folder as a book that isn't in the library (FR131). It reads what the library would read, it only
/// reads the listener's item, the library never hears of it, and one that comes to nothing leaves nothing.
final class TemporaryBookImportTests: TemporaryBookTestCase {

    // MARK: - The same book

    /// Every kind of item gives the text, chapters, tracks and details that its import into the library gives, under an ID
    /// of its own.
    func testEveryItemIsReadAsTheLibraryReadsIt() throws {
        for source in try itemsOfEveryKind() {
            let name = source.lastPathComponent
            let listed = try LibraryViewModel.importSource(
                source, asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
            )
            let owner = try TemporaryBook.make(from: source)
            defer { owner.end() }
            XCTAssertNotEqual(owner.imported.book.id, listed.book.id, name)
            XCTAssertEqual(owner.imported.notice, listed.notice, name)
            XCTAssertEqual(owner.imported.report.isComplete, listed.report.isComplete, name)
            XCTAssertTrue(owner.imported.book.tmbDirectory.path.hasPrefix(MachineLocalPaths.temporaryBooks.path + "/"), name)
            try assertSamePackage(owner.imported.book, listed.book, name)
        }
    }

    /// A locked file stays locked, as the library makes it. No password is asked for, tried, kept or forgotten.
    func testALockedFileBecomesALockedBookWithoutATriedPassword() throws {
        let store = WatchedCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let source = try makeLockedPDF()
        let owner = try TemporaryBook.make(from: source)
        defer { owner.end() }
        CredentialStores.waitForWrites()
        XCTAssertEqual(store.calls.value, [])
        XCTAssertTrue(owner.imported.isLocked)
        let listed = try LibraryViewModel.importSource(
            source, asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
        )
        XCTAssertTrue(listed.isLocked)
        try assertSamePackage(owner.imported.book, listed.book, source.lastPathComponent)
    }

    /// A file that TextMouth protected opens with its own password. It is unpacked inside the private home whenever its text
    /// has to be read, and nothing unlocked stays there.
    func testAFileThatTextMouthProtectedIsReadOnceItIsUnlocked() throws {
        let password = Secret("nine gates")
        let listed = try FileImportService.importFile(from: note(), toFolder: shelf)
        let sealed = try BookProtection.apply(.protect(password), to: listed).book.bookFileURL
        let source = sources.appendingPathComponent("Harbour Notes.txt.cbz")
        try FileManager.default.copyItem(at: sealed, to: source)
        let owner = try TemporaryBook.make(from: source)
        defer { owner.end() }
        let book = owner.imported.book, file = book.bookFileURL
        addTeardownBlock {
            PasswordChangeJournal.finish(listed.id)
            for url in [sealed, file] { ProtectionDetector.forget(url) }
        }
        XCTAssertTrue(owner.imported.isLocked)
        XCTAssertThrowsError(try BookContentAnalysisService.load(book: book)) { XCTAssertTrue($0 is BookLockedError, "\($0)") }

        try UnlockedSources.unlock(fileAt: file, format: book.format, password: password)
        defer { UnlockedSources.release(file) }
        let locked = traces()
        for readsAgain in [false, true] {
            let read = try BookContentAnalysisService.load(book: book, regenerateTextCache: readsAgain).content
            XCTAssertTrue(read.chapters.contains { $0.text.contains("The second ferry") }, "read again: \(readsAgain)")
            // The reading that is kept for the next opening is sealed too.
            XCTAssertEqual(traces().subtracting(locked).filter { !$0.hasSuffix("/\(SealedText.name)") }, [])
        }
    }

    /// An archive with one book is that book, and so is a folder with one unpacked book in it.
    func testTheOneBookOfAnArchiveOrFolderIsImported() throws {
        let note = try note()
        let listed = try FileImportService.importFile(from: note, toFolder: shelf)
        let archive = try zip("Papers.zip", [TestZIPEntry("Papers/\(note.lastPathComponent)", Data(contentsOf: note))])
        let fromArchive = try TemporaryBook.make(from: archive)
        defer { fromArchive.end() }
        XCTAssertNil(fromArchive.imported.notice)
        XCTAssertEqual(fromArchive.imported.book.md5Hash, listed.md5Hash)
        XCTAssertEqual(try text(of: fromArchive.imported.book), try text(of: listed))

        try DAISYPackageFixtures.writeFolder(PublicationFolderFixtures.epub(), named: "Shelf/Almanac", in: sources)
        let fromFolder = try TemporaryBook.make(from: sources.appendingPathComponent("Shelf", isDirectory: true))
        defer { fromFolder.end() }
        XCTAssertEqual(fromFolder.imported.book.format, .epub)
        XCTAssertTrue(try text(of: fromFolder.imported.book).contains(PublicationFolderFixtures.epubSentence))
    }

    /// Which of several books it should be is not for the import to say.
    func testSeveralBooksAreNamedAndNoneIsMade() throws {
        let archive = try zip("Papers.zip", [
            TestZIPEntry("Harbour.txt", Data("Nine boats.".utf8)), TestZIPEntry("Moorings.md", Data("Ten buoys.".utf8)),
        ])
        try DAISYPackageFixtures.writeFolder(PublicationFolderFixtures.epub(), named: "Shelf/Almanac", in: sources)
        try write("A third thing to read.", to: "Shelf/Notes.txt")
        let idle = traces()
        for (source, names) in [
            (archive, ["Harbour.txt", "Moorings.md"]),
            (sources.appendingPathComponent("Shelf", isDirectory: true), ["Almanac", "Notes.txt"]),
        ] {
            XCTAssertThrowsError(try TemporaryBook.make(from: source), source.lastPathComponent) { error in
                XCTAssertEqual((error as? SeveralBooksFound)?.names, names, "\(error)")
            }
            XCTAssertEqual(traces(), idle, source.lastPathComponent)
        }
    }

    /// Whoever names one of an archive's books by its path there, as a reload does, gets that one and is asked nothing.
    func testTheBookThatIsNamedInItsArchiveIsMade() throws {
        let archive = try zip("Papers.zip", [
            TestZIPEntry("Harbour.txt", Data("Nine boats.".utf8)), TestZIPEntry("Old/Moorings.md", Data("Ten buoys.".utf8)),
        ])
        var chosen = WebSource(address: try XCTUnwrap(URL(string: "https://example.invalid/papers")))
        chosen.archiveMember = ["Old/Moorings.md"]
        let home = try LibraryHome.temporary()
        defer { home.remove() }
        let book = try ImportRun.$home.withValue(home) {
            try FileImportService.reloadArchive(at: archive, web: WebImportOrigin(source: chosen), toFolder: "", observer: nil)
        }
        XCTAssertTrue(book.home == home)
        XCTAssertTrue(try text(of: book).contains("Ten buoys."))
    }

    // MARK: - The listener's item

    /// Whatever "After Importing a Book" says, the item is the same to the byte, date and link once it has become a
    /// temporary book, and also once that book has gone. Nothing is asked about it.
    @MainActor
    func testTheItemStaysAsItIsWhateverTheSettingSays() async throws {
        let config = ConfigService.shared
        let behavior = config.config.importDeleteBehavior
        let movesToTrash = config.config.moveToTrashInsteadOfDeleting
        defer {
            config.config.importDeleteBehavior = behavior
            config.config.moveToTrashInsteadOfDeleting = movesToTrash
        }
        let note = try note()
        let folder = try tracks()
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Notes.txt"), withDestinationURL: note)
        let items = [
            note, folder, try package("Locks and Weirs"),
            try zip("Papers.zip", [TestZIPEntry("Moorings.md", Data("# Moorings\n\nTen buoys.".utf8))]),
        ]
        let before = try ItemOnDisk.all(in: sources)
        for trash in [false, true] {
            config.config.importDeleteBehavior = .deleteAfterImport
            config.config.moveToTrashInsteadOfDeleting = trash
            for source in items {
                let name = source.lastPathComponent
                let library = LibraryViewModel(initializeServices: false)
                let owner = try await library.importTemporaryBook(from: source).get()
                await waitForMainQueueTurnAsync()
                XCTAssertEqual(try ItemOnDisk.all(in: sources), before, name)
                XCTAssertTrue(library.library.books.isEmpty, name)
                XCTAssertTrue(library.importDecisions.isEmpty, name)
                XCTAssertFalse(library.showError, name)
                owner.end()
                TemporaryBook.waitForRemovals()
                XCTAssertFalse(isThere(try directory(of: owner.imported.book)), name)
                XCTAssertEqual(try ItemOnDisk.all(in: sources), before, name)
            }
        }
    }

    // MARK: - The listener's library

    /// The library holds the same book, and one that Remove from Library Only kept. A temporary copy of each changes
    /// nothing in the library's folder, its index, the checkpoints, the sync's record and the caches that go by an ID.
    @MainActor
    func testTheLibraryHearsNothingOfIt() async throws {
        let note = try note()
        let listed = try FileImportService.importFile(from: note, toFolder: shelf)
        let retired = try FileImportService.importFile(from: try self.note("Retired.txt"), toFolder: shelf)
        try RemovedFromLibraryMarker(book: retired).write(into: retired.tmbDirectory)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [listed])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library.library))
        let sync = SyncLocalFiles(dataDirectory: TextMouthPaths.root, storeID: UUID())
        try sync.saveBaseline(.of(library.library, contents: [:]))
        try JSONEncoder().encode(["books": [listed.id]]).write(to: TextMouthPaths.readingCheckpointsFile)
        let caches = [
            ReadingTextCache.shared.url(for: listed.id), FormattedDocumentMapCache.shared.url(for: listed.id),
            TranscriptAudioSecondLook(for: listed).memory, HeldTextReadings.file(of: listed.id),
        ]
        addTeardownBlock {
            for url in caches + [sync.root] { try? FileManager.default.removeItem(at: url) }
        }
        for cache in caches {
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("The listener's".utf8).write(to: cache, options: .withoutOverwriting)
        }
        var watched = caches + [TextMouthPaths.libraryIndexFile, TextMouthPaths.readingCheckpointsFile, sync.root, TextMouthPaths.libraryDir]
        #if os(iOS)
        // The iPhone's record of what it imported.
        let support = try XCTUnwrap(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        let imports = support.appendingPathComponent(PhoneImportCopyPlan.scratchFolderName, isDirectory: true)
        if isThere(imports) { watched.append(imports) }
        #endif
        let before = try watched.map { try ItemOnDisk.all(in: $0) }

        for source in [note, listed.tmbDirectory, retired.tmbDirectory] {
            let name = source.lastPathComponent
            let owner = try await library.importTemporaryBook(from: source).get()
            let book = owner.imported.book
            XCTAssertFalse([listed.id, retired.id].contains(book.id), name)
            XCTAssertEqual(try text(of: book), try text(of: source == retired.tmbDirectory ? retired : listed), name)
            let model = try XCTUnwrap(owner.claim())
            model.library.books[0].readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 9)
            model.home.save(model.library, updating: model.library.books[0])
            try model.home.waitForSaves()
            LibraryPersistenceService.flushPendingSave()
            XCTAssertEqual(try watched.map { try ItemOnDisk.all(in: $0) }, before, name)
            // Nothing of this device's own that goes by an ID knows the book, outside its home.
            let shared = [MachineLocalPaths.root, MachineLocalPaths.caches].flatMap {
                (try? FileManager.default.subpathsOfDirectory(atPath: $0.path)) ?? []
            }.filter { !$0.hasPrefix(MachineLocalPaths.temporaryBooks.lastPathComponent + "/") }
            XCTAssertEqual(shared.filter { $0.contains(book.id.uuidString) }, [], name)
            owner.end()
            TemporaryBook.waitForRemovals()
            XCTAssertEqual(try watched.map { try ItemOnDisk.all(in: $0) }, before, name)
        }
        XCTAssertEqual(library.library.books.map(\.id), [listed.id])
        XCTAssertTrue(library.importDecisions.isEmpty)
        XCTAssertTrue(RemovedFromLibraryMarker.retires(retired))
    }

    /// The log keeps neither the file's name nor its folder's, whether the import succeeds or fails. A library's import of
    /// the same file says both, so the search for them means something.
    @MainActor
    func testNoLineOfTheLogNamesTheItem() async throws {
        let mark = "Quillfeather-\(UUID().uuidString.prefix(8))"
        let blank = try write("  \n\n ", to: "\(mark)/\(mark).txt")
        let note = try note("\(mark)/\(mark) Notes.txt")
        let library = LibraryViewModel(initializeServices: false)
        let failures = "IMPORT_FAILED: a temporary book:"
        let failed = debugLogLines(containing: failures).count
        guard case .failure(let error) = await library.importTemporaryBook(from: blank) else {
            return XCTFail("a text without a word is no book")
        }
        XCTAssertEqual((error as? ImportFailure)?.step, .readingText)
        XCTAssertEqual((error as? ImportFailure)?.fileName, blank.lastPathComponent, "the listener is told which file it was")
        for source in [note, try zip("\(mark).zip", [TestZIPEntry("\(mark).txt", Data(contentsOf: note))])] {
            try await library.importTemporaryBook(from: source).get().end()
        }
        TemporaryBook.waitForRemovals()
        XCTAssertEqual(debugLogLines(containing: mark), [])
        XCTAssertEqual(debugLogLines(containing: failures).count, failed + 1)
        XCTAssertThrowsError(try LibraryViewModel.importSource(
            blank, asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
        ))
        XCTAssertFalse(debugLogLines(containing: mark).isEmpty)
    }

    // MARK: - An import that comes to nothing

    /// A Cancel at whatever an import tells of, the publication and what follows it included, and a full disk at each of
    /// its steps leave nothing in any folder. All that it builds on its way is in the private home.
    func testAStopAtAnyPointLeavesNothing() throws {
        let note = try note()
        let evenings = try tracks()
        let sound = try ["01 First Evening.wav", "02 Second Evening.wav"].map {
            TestZIPEntry($0, try Data(contentsOf: evenings.appendingPathComponent($0)))
        }
        let items = [
            note, evenings, try package("Locks and Weirs"), try zip("Evenings.zip", sound),
            try zip("Papers.zip", [TestZIPEntry(note.lastPathComponent, Data(contentsOf: note))]),
        ]
        let idle = traces()
        for source in items {
            // Nothing stops this one. It says what can be stopped, and whether that is a step, which can fail.
            var canFail: [Bool] = []
            let whole = try TemporaryBook.make(from: source, observers: observers { isStep in
                canFail.append(isStep)
                let elsewhere = self.traces().subtracting(idle).filter {
                    !$0.hasPrefix(MachineLocalPaths.temporaryBooks.lastPathComponent + "/")
                }
                XCTAssertEqual(elsewhere, [], source.lastPathComponent)
            })
            whole.end()
            TemporaryBook.waitForRemovals()
            XCTAssertEqual(traces(), idle, source.lastPathComponent)
            XCTAssertGreaterThanOrEqual(canFail.count, 4, source.lastPathComponent)

            for (point, isStep) in canFail.enumerated() {
                for isCancel in isStep ? [true, false] : [true] {
                    let words = "\(source.lastPathComponent), point \(point), \(isCancel ? "a Cancel" : "a full disk")"
                    let cancellation = ImportCancellation()
                    var told = 0
                    XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
                        try TemporaryBook.make(from: source, observers: observers { _ in
                            defer { told += 1 }
                            guard told == point else { return }
                            guard isCancel else { throw CocoaError(.fileWriteOutOfSpace) }
                            cancellation.cancel()
                        })
                    }, words) { error in
                        XCTAssertEqual(error is ImportCancelled, isCancel, "\(words): \(error)")
                    }
                    XCTAssertEqual(traces(), idle, words)
                }
            }
        }
        // One that was cancelled while it waited never begins.
        let cancelled = ImportCancellation()
        cancelled.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancelled) {
            try TemporaryBook.make(from: note, observers: observers { _ in XCTFail("it began") })
        }) { XCTAssertTrue($0 is ImportCancelled, "\($0)") }
        XCTAssertEqual(traces(), idle)
    }

    /// Another program writes the item while it is copied. What came of it is refused, and the item is as that program left it.
    func testAnItemThatChangesWhileItIsCopiedIsRefused() throws {
        let folder = try tracks()
        let package = try package("Locks and Weirs")
        for (source, changed) in [
            (try note(), "Harbour Notes.txt"), (folder, "Three Evenings/02 Second Evening.wav"),
            (package, "Locks and Weirs.tmb/Locks and Weirs.txt"),
        ] {
            let file = sources.appendingPathComponent(changed)
            let later = try Data(contentsOf: file) + Data("One line more.".utf8)
            let idle = traces()
            XCTAssertThrowsError(try TemporaryBook.make(from: source, observers: CollectionImportObservers(book: {
                { step, _ in if step == .copying { try later.write(to: file) } }
            })), changed) { error in
                XCTAssertNotNil(error as? ImportFailure, "\(error)")
            }
            XCTAssertEqual(traces(), idle, changed)
            XCTAssertEqual(try Data(contentsOf: file), later, changed)
        }
    }

    /// Room for twice the item's size is asked for once, of the disk with the private home, before anything is copied. An
    /// original that a package keeps out of sight takes room as well.
    func testTwiceTheItemsSizeHasToBeFree() throws {
        let reserve = Int64(1_000)
        let package = try package("Locks and Weirs") { book in
            let kept = book.tmbDirectory.appendingPathComponent(ImportAudioConverter.keptOriginalsFolderName, isDirectory: true)
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: false)
            try Data(repeating: 7, count: 5_000).write(to: kept.appendingPathComponent("Locks and Weirs.wav"))
        }
        for source in [try note(), try tracks(), package] {
            let size = try ItemOnDisk.all(in: source).keys.reduce(Int64(0)) { sum, path in
                let file = path.isEmpty ? source : source.appendingPathComponent(path)
                return sum + (file.isFolder ? 0 : Int64(try Data(contentsOf: file).count))
            }
            let asked = LockedValue<[String]>([])
            func making(withFree free: Int64) throws -> TemporaryBook {
                var limits = ArchiveLimits.standard
                limits.freeSpaceReserve = reserve
                limits.freeSpace = { place in
                    asked.value.append(place.path)
                    return free + reserve
                }
                return try ArchiveLimits.$current.withValue(limits) { try TemporaryBook.make(from: source) }
            }
            let idle = traces()
            XCTAssertThrowsError(try making(withFree: 2 * size - 1), source.lastPathComponent) { error in
                XCTAssertEqual((error as? ImportFailure)?.step, .preparingPackage, "\(error)")
                XCTAssertEqual(((error as? ImportFailure)?.underlying as? CocoaError)?.code, .fileWriteOutOfSpace)
            }
            XCTAssertEqual(asked.value.count, 1, source.lastPathComponent)
            XCTAssertEqual(traces(), idle, source.lastPathComponent)
            try making(withFree: 2 * size).end()
            TemporaryBook.waitForRemovals()
            XCTAssertEqual(asked.value.filter { !$0.hasPrefix(MachineLocalPaths.temporaryBooks.path + "/") }, [])
        }
    }

    /// The overlay's Cancel reaches the import under way and one that waits behind another.
    @MainActor
    func testCancelReachesTheImportOnTheQueue() async throws {
        let note = try note()
        let library = LibraryViewModel(initializeServices: false)
        let queue = library.importOperationQueue
        let idle = traces()
        queue.stepObserver = { step, _ in
            if step == .readingText { DispatchQueue.main.sync { library.cancelImports() } }
        }
        let running = await library.importTemporaryBook(from: note)
        queue.stepObserver = nil

        let queued = LockedValue(0)
        queue.onActivityChanged = { queued.value = $0 }
        let gate = DispatchSemaphore(value: 0)
        library.enqueueImport { _ = gate.wait(timeout: .now() + 20) }
        let task = Task { await library.importTemporaryBook(from: note) }
        let isWaiting = await eventually { queued.value == 2 }
        library.cancelImports()
        gate.signal()
        let waiting = await task.value

        XCTAssertTrue(isWaiting)
        for outcome in [running, waiting] {
            guard case .failure(let error) = outcome else {
                XCTFail("a cancelled import made a book")
                continue
            }
            XCTAssertTrue(error is ImportCancelled, "\(error)")
        }
        XCTAssertEqual(traces(), idle)
    }

    // MARK: - What leads outside

    /// Archives and packages with a path or a link that leads out of them are refused. Nothing out there is read into a
    /// book, written or removed.
    func testWhatLeadsOutsideIsRefused() throws {
        let outside = try write("Nobody asked for this one.", to: "Elsewhere/Outside.txt")
        let inside = TestZIPEntry("Inside.txt", Data("Nine boats.".utf8))
        let linked = try package("A Link Inside") { book in
            try FileManager.default.createSymbolicLink(
                at: book.tmbDirectory.appendingPathComponent("Pictures"), withDestinationURL: outside.deletingLastPathComponent()
            )
        }
        let named = try package("A Name Outside") { book in
            try rewriteRecord(of: book) { $0.metadata.originalFileName = "../Elsewhere/Outside.txt" }
        }
        // As an audiobook, the folder around this one would be the book, with a track in it.
        let around = try track("Around/Outside.wav", seconds: 0.5).deletingLastPathComponent()
        let climbing = around.appendingPathComponent("A Folder Outside.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: climbing, withIntermediateDirectories: false)
        try BookInfo(metadata: BookMetadata(title: "Outside", format: .audio, md5Hash: "outside", originalFileName: ".."))
            .save(to: climbing)
        let items = [
            linked, named, climbing,
            try zip("A Path Outside.zip", [inside, TestZIPEntry("../../Outside.txt", Data("Written outside.".utf8))]),
            try zip("A Link Outside.zip", [inside, .link("Outside.txt", to: outside.path)]),
        ]
        let before = try ItemOnDisk.all(in: sources)
        let idle = traces()
        for source in items {
            XCTAssertThrowsError(try TemporaryBook.make(from: source), source.lastPathComponent) { error in
                XCTAssertNotNil(error as? ImportFailure, "\(source.lastPathComponent): \(error)")
            }
            XCTAssertEqual(traces(), idle, source.lastPathComponent)
            XCTAssertEqual(try ItemOnDisk.all(in: sources), before, source.lastPathComponent)
        }
    }

    /// A link among a folder's tracks and a playlist's entry for a file elsewhere give the book no track.
    func testNoTrackComesFromElsewhere() throws {
        let folder = try tracks()
        let outside = try track("Elsewhere.wav", seconds: 0.5)
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("03 Third Evening.wav"), withDestinationURL: outside
        )
        let playlist = try copyOfFormatSample("m3u").appendingPathComponent("edge-cases.m3u")
        // The entry that leads out of the playlist's folder finds a real recording there.
        let around = playlist.deletingLastPathComponent().deletingLastPathComponent()
        try FileManager.default.copyItem(at: outside, to: around.appendingPathComponent("outside-the-folder.wav"))
        let before = [try ItemOnDisk.all(in: sources), try ItemOnDisk.all(in: around)]
        for (source, tracks) in [
            (folder, ["01 First Evening.wav", "02 Second Evening.wav"]), (playlist, ["tone1.wav", "tone2.wav"]),
        ] {
            let owner = try TemporaryBook.make(from: source)
            let files = try FileManager.default.subpathsOfDirectory(atPath: owner.imported.book.tmbDirectory.path)
            let recordings = files.map { ($0 as NSString).lastPathComponent }.filter {
                BookFormat.format(forExtension: ($0 as NSString).pathExtension) == .audio
            }
            XCTAssertEqual(recordings.sorted(), tracks, source.lastPathComponent)
            owner.end()
            TemporaryBook.waitForRemovals()
        }
        XCTAssertEqual([try ItemOnDisk.all(in: sources), try ItemOnDisk.all(in: around)], before)
    }

    // MARK: - A TextMouth package

    /// The copy of a package has its text, places, bookmarks and settings. What ties the package to a feed, a web address,
    /// the sync or a library stays behind, and the copy has an ID of its own.
    func testAPackageBecomesABookOfItsOwn() throws {
        let marker = TextMouthPaths.removedFromLibraryMarkerPath(in: sources).lastPathComponent
        let source = try package("Ferry Crossings") { book in
            try rewriteRecord(of: book) { info in
                info.metadata.feedLink = FeedBookLink(feedID: UUID(), itemID: "crossing-7")
                info.metadata.webSource = WebSource(address: try XCTUnwrap(URL(string: "https://example.invalid/crossings")))
                info.state.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 9)
                info.state.localWPM = 260
                info.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 30, label: "The second ferry")]
            }
            try RemovedFromLibraryMarker(book: book).write(into: book.tmbDirectory)
            try DuplicateQuestionMarker.write(into: book.tmbDirectory)
            try StoreFetch.write(StorePointer(
                formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: book.id, manifest: "m.json", uploaded: "m.json",
                files: []
            ), in: book.tmbDirectory)
        }
        let left = [StorePointer.fileName, DuplicateQuestionMarker.fileName, marker]
        XCTAssertTrue(Set(left).isSubset(of: namesOfFiles(in: source)), "the package has what must stay behind")
        let original = try BookInfo.load(from: source)
        // The record beside the text while it is read, by which the listener's choices of how to read it are found.
        var readUnder: [UUID] = []
        let owner = try TemporaryBook.make(from: source, observers: CollectionImportObservers(book: {
            { step, package in
                if step == .readingText { try readUnder.append(BookInfo.load(from: package).metadata.bookID) }
            }
        }))
        defer { owner.end() }
        let book = owner.imported.book
        XCTAssertEqual(readUnder, [book.id])
        let record = try BookInfo.load(from: book.tmbDirectory)

        XCTAssertNotEqual(book.id, original.metadata.bookID)
        XCTAssertEqual(record.metadata.bookID, book.id)
        XCTAssertNil(book.feedLink)
        XCTAssertNil(record.metadata.feedLink)
        XCTAssertNil(book.webSource)
        XCTAssertNil(record.metadata.webSource)
        XCTAssertEqual(book.sourceFilePath, source.path)
        XCTAssertEqual(record.metadata.sourceFilePath, source.path)
        XCTAssertTrue(Set(left).isDisjoint(with: namesOfFiles(in: book.tmbDirectory)))

        XCTAssertEqual(book.title, original.metadata.title)
        XCTAssertEqual(book.readingPosition?.characterOffset, 9)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 9)
        XCTAssertEqual(book.localWPM, 260)
        for bookmarks in [book.bookmarks, record.bookmarks] {
            XCTAssertEqual(bookmarks.map(\.label), ["The second ferry"])
            XCTAssertEqual(bookmarks.map(\.characterOffset), [30])
        }
        XCTAssertEqual(try text(of: book), try String(contentsOf: source.appendingPathComponent("content.md"), encoding: .utf8))

        // Without its record, the package is known by its marker.
        try FileManager.default.removeItem(at: TextMouthPaths.bookInfoPath(in: source))
        let retired = try TemporaryBook.make(from: source)
        defer { retired.end() }
        XCTAssertEqual(retired.imported.book.title, original.metadata.title)
        XCTAssertNotEqual(retired.imported.book.id, original.metadata.bookID)
        XCTAssertEqual(try text(of: retired.imported.book), try text(of: book))
        XCTAssertTrue(Set(left).isDisjoint(with: namesOfFiles(in: retired.imported.book.tmbDirectory)))
    }

    /// A package whose text an earlier TextMouth read is read again. The place goes to the same words at once, since no
    /// later launch finishes what this import begins.
    func testAPlaceFollowsItsWordsIntoATextReadAnew() throws {
        let version = "3.0.3"
        let source = try package("Weather at Sea") { book in
            let cache = MarkdownCacheService.cacheURL(for: book)
            let older = try String(contentsOf: cache, encoding: .utf8).replacingOccurrences(
                of: "The second ferry", with: "An older reading kept a sentence about the eels.\n\nThe second ferry"
            )
            XCTAssertNotEqual(Data(older.utf8), try Data(contentsOf: cache))
            try Data(older.utf8).write(to: cache, options: .atomic)
            let content = try MarkdownCacheService.loadFromCache(for: book)
            let offset = try XCTUnwrap(content.chapters.first.map { ($0.text as NSString).range(of: "The second ferry").location })
            let anchor = content.anchor(
                at: TextPlace(chapter: 0, offset: offset), measuredIn: TextAnchor.measure(ofTextCachedBy: version)
            )
            try rewriteRecord(of: book) { info in
                info.state.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: offset, anchor: anchor)
                info.state.cacheFormatVersion = version
                info.state.textCacheFingerprint = nil
                info.contentIndex = nil
            }
        }
        let owner = try TemporaryBook.make(from: source)
        defer { owner.end() }
        let book = owner.imported.book
        let chapter = try XCTUnwrap(MarkdownCacheService.loadFromCache(for: book).chapters.first).text as NSString
        XCTAssertFalse(chapter.contains("eels"))
        let place = try XCTUnwrap(book.readingPosition)
        XCTAssertEqual(place.characterOffset, chapter.range(of: "The second ferry").location)
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, place.characterOffset)
        XCTAssertEqual(namesOfFiles(in: book.home.localFolder(MachineLocalPaths.placeSnapshots)), [])
    }

    #if os(macOS)
    /// The words that the listener wrote into a book stay in the copy of its package.
    func testAnEditedTextComesAlong() throws {
        let sentence = "The harbour master added this line."
        let source = try package("Harbour Rules") { book in
            _ = try takingTextEdit(of: book) { $0 + "\n\n\(sentence)\n" }
        }
        let owner = try TemporaryBook.make(from: source)
        defer { owner.end() }
        let book = owner.imported.book
        XCTAssertTrue(try text(of: book).contains(sentence))
        XCTAssertNotNil(book.editedText)
        let read = try BookContentAnalysisService.load(book: book).content
        XCTAssertTrue(read.chapters.contains { $0.text.contains(sentence) })
    }
    #endif

    // MARK: - Helpers

    /// One item of every kind that an import has a route of its own for.
    private func itemsOfEveryKind() throws -> [URL] {
        let books = try ["alice.epub", "alice.docx", "test_formatted.pdf"].map { name in
            let copy = sources.appendingPathComponent(name)
            try FileManager.default.copyItem(at: requireFile(name), to: copy)
            return copy
        }
        let talking = try DAISYPackageFixtures.writeFolder(
            DAISYPackageFixtures.navigationBook.filter { !$0.key.hasPrefix("audio/") }
                .mapValues { $0.replacingOccurrences(of: ".mp3", with: ".wav") },
            named: "Splicing Read Aloud", in: sources
        )
        try track("\(talking.lastPathComponent)/audio/part1.wav", seconds: 10)
        try track("\(talking.lastPathComponent)/audio/part2.wav", seconds: 11.5)
        return books + [
            try note(), try write("# Locks\n\nNine gates.\n\n## Keepers\n\nOne at *each* gate.\n", to: "Locks.md"),
            try copyOfFormatSample("brf/grade2-short.brf"), try track("One Evening.wav", seconds: 1), try tracks(), talking,
            try DAISYPackageFixtures.writeFolder(DAISYPackageFixtures.silentNavigationBook, named: "Rope Splicing", in: sources),
            try DAISYPackageFixtures.writeFolder(PublicationFolderFixtures.epub(), named: "Almanac", in: sources),
        ]
    }

    /// Observers that ask `told` at each step of a book, which can fail there, and at each turn of an extraction or a batch.
    private func observers(_ told: @escaping (_ isStep: Bool) throws -> Void) -> CollectionImportObservers {
        CollectionImportObservers(
            book: { { _, _ in try told(true) } }, extraction: { { _ in try? told(false) } }, batch: { _ in try? told(false) }
        )
    }

    /// The text that the reader opens.
    private func text(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    /// Compares two packages file by file: records without what is each import's own, other files by their bytes. A track that
    /// the import encoded holds the time of its encoding, so there the name has to do.
    private func assertSamePackage(_ book: Book, _ listed: Book, _ name: String, line: UInt = #line) throws {
        let files = try [book, listed].map { try FolderContents.allRegularFilePaths(in: $0.tmbDirectory, keepsHidden: { _ in true }) }
        XCTAssertEqual(files[0].sorted(), files[1].sorted(), name, line: line)
        for path in Set(files[0]).intersection(files[1]) where !["m4a", "mp4", "caf"].contains((path as NSString).pathExtension) {
            let pair = try [book, listed].map { try Data(contentsOf: $0.tmbDirectory.appendingPathComponent(path)) }
            guard (path as NSString).pathExtension == "json" else {
                XCTAssertTrue(pair[0] == pair[1], "\(name): \(path) differs", line: line)
                continue
            }
            let lines = try pair.map { try record($0).components(separatedBy: "\n") }
            XCTAssertEqual(Set(lines[0]).symmetricDifference(lines[1]).sorted(), [], "\(name): \(path)", line: line)
            XCTAssertTrue(lines[0] == lines[1], "\(name): \(path) has another order", line: line)
        }
    }

    /// The JSON in `data`, a value on each line, without what is each import's own: IDs, dates, places and fingerprints.
    private func record(_ data: Data) throws -> String {
        let own: Set<String> = [
            "bookID", "dateAdded", "generatedAt", "createdAt", "folderPath", "tmbDirectoryName", "textCacheFingerprint", "fingerprint",
        ]
        func shared(_ value: Any) -> Any {
            if let fields = value as? [String: Any] { return fields.filter { !own.contains($0.key) }.mapValues(shared) }
            return (value as? [Any])?.map(shared) ?? value
        }
        let json = shared(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
        let text = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed])
        return String(decoding: text, as: UTF8.self)
    }
}

/// Knows no password, and notes whatever it is asked to do.
private final class WatchedCredentialStore: CredentialStore {
    let calls = LockedValue<[String]>([])

    func password(forBook key: String) -> Secret? {
        calls.value.append("password")
        return nil
    }

    func rememberedPasswords() -> [Secret] {
        calls.value.append("rememberedPasswords")
        return []
    }

    func remember(_ secret: Secret, forBook key: String) -> Bool {
        calls.value.append("remember")
        return true
    }

    func forget(forBook key: String) { calls.value.append("forget") }
}
