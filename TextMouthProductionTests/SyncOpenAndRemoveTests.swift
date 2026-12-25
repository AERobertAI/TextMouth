import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What a sync does with a book another device has, and a book another
/// device removed, where the library's own parts meet it (FR43): opening a
/// placeholder in a local library, a feed item the sync removes, and the
/// books a removal leaves because they are busy. Each test names the
/// behavior it pins, and fails when that behavior is taken out.
@MainActor
final class SyncOpenAndRemoveTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox!
    /// Packages and folders a test made in the hosted library, removed after it.
    private var made: [URL] = []

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDown() async throws {
        sandbox?.restore()
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
    }

    // MARK: - Fixtures

    /// A placeholder package in the hosted library for a book another device has.
    private func makePlaceholder(_ title: String) throws -> Book {
        let book = Book(id: UUID(), title: title, author: "Test Fixture", format: .txt, filePath: "", md5Hash: "", folderPath: "")
        let content = SyncContent(
            manifest: "m.manifest.json", format: .txt, dateAdded: Date(timeIntervalSince1970: 1_790_000_000),
            md5Hash: "open-\(UUID().uuidString)", totalWordCount: nil, audioDuration: nil
        )
        let made = try SyncPlaceholder.makePackage(for: SyncNewBook(book: book, content: content), storeID: UUID())
        self.made.append(made.tmbDirectory)
        return made
    }

    /// An application that removes `ids` and gives `keys` as applied.
    private func removal(of ids: [UUID], keys: Set<SyncKey>) -> SyncApplication {
        SyncApplication(
            library: Library(), booksToAdd: [], booksToRemove: ids, movesPackages: false,
            entriesToRecord: [:], appliedKeys: keys
        )
    }

    // MARK: - Opening a placeholder

    /// The fetches `StoreBookStorage` was asked for, for a placeholder in a
    /// library that is not in a cloud folder, and when each one's work ended.
    private final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [UUID] = []
        private var ended = 0
        /// The most fetches under way at once so far: begun, their work not yet ended.
        private var mostUnderWay = 0
        /// The fetches waiting for the test to let them go.
        private var waiting: [CheckedContinuation<Void, Never>] = []
        /// The number of the last fetch the test let go: every fetch up to it ends without waiting.
        private var letGoThrough = 0

        /// Notes that a fetch of `bookID` began, and returns its number: 1 for the first.
        @discardableResult
        func began(_ bookID: UUID) -> Int {
            lock.lock(); defer { lock.unlock() }
            asked.append(bookID)
            mostUnderWay = max(mostUnderWay, asked.count - ended)
            return asked.count
        }

        /// Notes that a fetch's work ended: it stopped, cancelled or not.
        func endedOne() {
            lock.lock(); defer { lock.unlock() }
            ended += 1
        }

        /// Lets the fetches begun so far end, waiting or about to wait; a fetch that begins later waits for the next
        /// call.
        func letGoOfFetchesUnderWay() { letGo(laterOnesToo: false) }

        /// Lets every fetch end, those under way and any that begins later, so that no task waits on after a test.
        func letGoOfEveryFetch() { letGo(laterOnesToo: true) }

        /// Resumes the waiting fetches, and lets the fetches begun so far (and with `laterOnesToo`, every later one)
        /// pass without waiting.
        private func letGo(laterOnesToo: Bool) {
            lock.lock()
            letGoThrough = laterOnesToo ? .max : max(letGoThrough, asked.count)
            let held = waiting
            waiting = []
            lock.unlock()
            for continuation in held { continuation.resume() }
        }

        /// Keeps fetch `number`'s `continuation` until the test lets it go, or resumes it at once when it was let go
        /// already.
        private func hold(_ number: Int, _ continuation: CheckedContinuation<Void, Never>) {
            lock.lock()
            let isLetGo = number <= letGoThrough
            if !isLetGo { waiting.append(continuation) }
            lock.unlock()
            if isLetGo { continuation.resume() }
        }

        var askedBooks: [UUID] {
            lock.lock(); defer { lock.unlock() }
            return asked
        }

        var endedCount: Int {
            lock.lock(); defer { lock.unlock() }
            return ended
        }

        /// How many fetches were under way at once at most: one when each fetch began only after the one before it
        /// had ended.
        var mostAtOnce: Int {
            lock.lock(); defer { lock.unlock() }
            return mostUnderWay
        }

        /// A `StoreBookStorage` fetcher whose work goes on past a cancel, as a fetch from the sync folder finishes
        /// the file under way: each fetch is recorded as it begins, waits until the test lets it go, cancelled or
        /// not, then throws `CancellationError` if it was cancelled, or with `bringingTheFiles` brings the book's
        /// files (`bringFiles(into:)`), and is recorded as ended. The first fetch fulfils the first of `started`,
        /// the second fetch the second. A fetch past the last fulfils nothing: an expectation fulfilled twice aborts
        /// the test host, so a fetch too many shows in `askedBooks` instead.
        func fetcher(
            fulfilling started: [XCTestExpectation], bringingTheFiles: Bool = false
        ) -> StoreBookStorage.Fetcher {
            { package, _ in
                let number = self.began(package.bookID)
                if number <= started.count {
                    started[number - 1].fulfill() // lint-ok: the k-th fetch alone fulfils the k-th expectation, once
                }
                // A checked continuation does not end when its task is cancelled: only the test lets it go.
                await withCheckedContinuation { self.hold(number, $0) }
                defer { self.endedOne() }
                try Task.checkCancellation()
                if bringingTheFiles { try Self.bringFiles(into: package.url) }
            }
        }

        /// Leaves the placeholder at `package` as a whole fetch leaves it: its file in place, and its pointer
        /// listing that file as on this device, so the book's files are no longer away.
        static func bringFiles(into package: URL) throws {
            guard var pointer = StoreFetch.pointer(in: package) else { throw CocoaError(.fileReadNoSuchFile) }
            let file = package.appendingPathComponent(SyncPlaceholder.defaultContentName)
            let text = Data("The text the fetch brought.".utf8)
            try text.write(to: file)
            let digest = try FileDigest.sha256(of: file)
            pointer.files = [StorePointer.File(
                path: file.lastPathComponent, sha256: digest, size: Int64(text.count),
                modified: StoreFetch.modified(file), onThisDevice: true
            )]
            try StoreFetch.write(pointer, in: package)
        }
    }

    /// A new record of fetches, whose fetches are all let go as the test
    /// ends, so that no fetch's task waits on after it.
    private func makeFetches() -> Fetches {
        let fetches = Fetches()
        addTeardownBlock { fetches.letGoOfEveryFetch() }
        return fetches
    }

    /// With the first fetch cancelled and a second one asked for, waits half
    /// a second while the first fetch works on, failing if the second begins
    /// meanwhile, and then lets the first fetch end.
    private func letGoOfTheFirstFetchOnceNoSecondBegan(
        _ fetches: Fetches, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(
            waitUntil(timeout: 0.5) { fetches.askedBooks.count > 1 },
            "the second fetch began while the cancelled one still worked", file: file, line: line
        )
        fetches.letGoOfFetchesUnderWay()
    }

    /// Opens `book`, a placeholder, in a reader over a `StoreBookStorage`
    /// whose fetches end only when the test lets them go and are recorded in
    /// `fetches`, which fulfils `started` as they begin
    /// (`Fetches.fetcher(fulfilling:)`). The reader's own loading asks (it
    /// starts in its initializer): no test asks again unless it says so.
    private func openPlaceholder(
        _ book: Book, fetches: Fetches, started: [XCTestExpectation]
    ) -> ReaderViewModel {
        let storage = StoreBookStorage(
            wrapping: LocalBookStorage(),
            isSyncOn: { true },
            fetcher: fetches.fetcher(fulfilling: started)
        )
        let states = BookCloudStates()
        states.setSyncIsOn(true)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: SettingsViewModel(initializeServices: false),
            cloud: ReaderCloudServices(storage: storage, states: states, isDataless: { _ in false })
        )
        reader.silenceSpeechForTesting()
        addTeardownBlock { @MainActor in reader.close() }
        return reader
    }

    /// A placeholder opened in a library that is not in a cloud folder takes
    /// the reader's download path, through `StoreBookStorage`, as a cloud
    /// book does, and one open fetches the book once. Without the reader's
    /// check for missing files while sync is on, the reader reads the absent
    /// file and no fetch is asked for; were one open to ask twice, two
    /// fetches of one book's files would be asked for, and this fails.
    func testAPlaceholderOpenedInALocalLibraryIsFetchedOnce() throws {
        let book = try makePlaceholder("Opened Away")
        let fetches = makeFetches()
        let started = expectation(description: "the fetch of the placeholder starts")
        let reader = openPlaceholder(book, fetches: fetches, started: [started])
        wait(for: [started], timeout: 20)
        XCTAssertEqual(fetches.askedBooks, [book.id], "one open asks for one fetch of the one book")
        XCTAssertNotNil(reader.cloudPhase, "the reader shows the download")
    }

    /// A book whose file was deleted outside TextMouth opens as a placeholder
    /// does, though its pointer says that the file is here: the reader
    /// fetches it, where it once tried to read the file that is gone.
    func testABookWhoseFileWasDeletedIsFetchedAsItOpens() throws {
        let book = try makePlaceholder("Deleted Outside")
        try Fetches.bringFiles(into: book.tmbDirectory)
        XCTAssertFalse(SyncPlaceholder.filesAreAway(book.tmbDirectory))
        try FileManager.default.removeItem(at: book.tmbDirectory.appendingPathComponent(SyncPlaceholder.defaultContentName))
        let fetches = makeFetches()
        let started = expectation(description: "the fetch of the deleted file starts")
        let reader = openPlaceholder(book, fetches: fetches, started: [started])
        wait(for: [started], timeout: 20)
        XCTAssertEqual(fetches.askedBooks, [book.id])
        XCTAssertNotNil(reader.cloudPhase, "the reader shows the download")
    }

    /// A book whose whole package was gone couldn't be opened. Once a sync
    /// has made its placeholder again (B173), the reader that failed fetches
    /// the book, with nothing asked of the listener; so does one whose load,
    /// begun while the package was gone, has yet to fail.
    func testAReaderThatFailedFetchesTheBookOnceItsPlaceholderIsBack() throws {
        for isStillLoading in [false, true] {
            let book = try makePlaceholder("Package Gone \(isStillLoading)")
            let aside = book.tmbDirectory.appendingPathExtension("aside")
            made.append(aside)
            try FileManager.default.moveItem(at: book.tmbDirectory, to: aside)
            let fetches = makeFetches()
            let started = expectation(description: "the fetch starts once the placeholder is back")
            let reader = openPlaceholder(book, fetches: fetches, started: [started])
            if !isStillLoading {
                XCTAssertTrue(waitUntil(timeout: 20) { reader.errorMessage != nil }, "a book without a package was opened")
            }
            XCTAssertEqual(reader.isLoading, isStillLoading)
            XCTAssertEqual(fetches.askedBooks, [])

            try FileManager.default.moveItem(at: aside, to: book.tmbDirectory)
            reader.libraryViewModel.bookUpdates.packagesCameBack([book.id])

            wait(for: [started], timeout: 20)
            XCTAssertEqual(fetches.askedBooks, [book.id])
            XCTAssertNil(reader.errorMessage)
            XCTAssertNotNil(reader.cloudPhase, "the reader shows the download")
        }
    }

    /// A reader that has the book goes on reading when the book's package,
    /// deleted meanwhile, is a placeholder again (B173): it fetches nothing.
    func testAReaderWithTheBookReadsOnWhenItsPlaceholderIsBack() throws {
        let book = try makePlaceholder("Read On")
        try Fetches.bringFiles(into: book.tmbDirectory)
        let fetches = makeFetches()
        let reader = openPlaceholder(book, fetches: fetches, started: [])
        XCTAssertTrue(waitUntil(timeout: 20) { reader.content != nil }, reader.errorMessage ?? "the book did not open")
        try FileManager.default.removeItem(at: book.tmbDirectory.appendingPathComponent(SyncPlaceholder.defaultContentName))

        reader.libraryViewModel.bookUpdates.packagesCameBack([book.id])

        XCTAssertFalse(reader.isLoading)
        XCTAssertNotNil(reader.content)
        XCTAssertEqual(fetches.askedBooks, [])
    }

    /// Were the reader asked to load again while its fetch runs (a retry, a
    /// library change), the first fetch is ended before the second begins:
    /// two fetches of one book never run at once. The reader cancels its
    /// download and asks for a new one at once; the cancelled fetch goes on
    /// until its file under way is in, and the storage begins the new fetch
    /// only once it has stopped (B51).
    func testASecondRequestEndsTheFirstFetchOfTheBook() throws {
        let book = try makePlaceholder("Asked Twice")
        let fetches = makeFetches()
        let first = expectation(description: "the opening's own fetch begins")
        let second = expectation(description: "the second fetch begins")
        let reader = openPlaceholder(book, fetches: fetches, started: [first, second])
        // The opening's own fetch runs: the reader showing its download is not
        // enough, since the reader shows it before its task asks for the fetch.
        wait(for: [first], timeout: 20)
        reader.loadContent()
        letGoOfTheFirstFetchOnceNoSecondBegan(fetches)
        wait(for: [second], timeout: 20)
        XCTAssertEqual(fetches.askedBooks, [book.id, book.id])
        XCTAssertGreaterThanOrEqual(fetches.endedCount, 1, "the first fetch was ended when the second was asked for")
        XCTAssertEqual(fetches.mostAtOnce, 1, "the second fetch began while the first one ran")
    }

    /// A second download of a book, asked for while the first one's fetch
    /// runs, begins its fetch only once the first fetch has stopped, whatever
    /// asks for the two (B51). Here the first download is let go only after
    /// the second is asked for, an order a reader's cancelled download can
    /// take, and the first fetch works on past the cancel, as a fetch from the
    /// sync folder finishes its file under way. A storage that waits only for
    /// the first download's stream, which ends at the cancel, or that fetches
    /// as soon as it is asked, runs both fetches at once, and this fails.
    func testASecondDownloadOfABookFetchesOnlyOnceTheFirstFetchHasStopped() throws {
        let book = try makePlaceholder("Fetched In Turn")
        let fetches = makeFetches()
        let first = expectation(description: "the first fetch begins")
        let second = expectation(description: "the second fetch begins")
        let storage = StoreBookStorage(
            wrapping: LocalBookStorage(), isSyncOn: { true }, fetcher: fetches.fetcher(fulfilling: [first, second])
        )
        let package = BookPackage(book)
        let firstDownload = storage.download(package)
        let firstReading = Task { for try await _ in firstDownload {} }
        wait(for: [first], timeout: 20)

        let secondDownload = storage.download(package)
        let secondReading = Task { for try await _ in secondDownload {} }
        firstReading.cancel()
        letGoOfTheFirstFetchOnceNoSecondBegan(fetches)
        wait(for: [second], timeout: 20)
        secondReading.cancel()

        XCTAssertEqual(fetches.askedBooks, [book.id, book.id])
        XCTAssertEqual(fetches.mostAtOnce, 1, "the second fetch began while the first one ran")
    }

    /// A download that waited for the download of the book asked for before
    /// it fetches nothing once that one has brought the files: the book is
    /// whole, and the download ends finished (B51). Download Now beside the
    /// reader's download view gives this order, and so does a reload asked
    /// during the last file, which the first fetch finishes. A download that
    /// fetched all the same would read the store's manifest again, and fail
    /// for a web book, whose first load leaves no pointer; here the second
    /// fetch is counted, and this fails.
    func testADownloadThatWaitedFetchesNothingOnceTheOneBeforeItBroughtTheFiles() async throws {
        let book = try makePlaceholder("Brought Meanwhile")
        let fetches = makeFetches()
        let first = expectation(description: "the first fetch begins")
        let storage = StoreBookStorage(
            wrapping: LocalBookStorage(), isSyncOn: { true },
            fetcher: fetches.fetcher(fulfilling: [first], bringingTheFiles: true)
        )
        let package = BookPackage(book)
        let firstDownload = storage.download(package)
        let firstReading = Task { for try await _ in firstDownload {} }
        await fulfillment(of: [first], timeout: 20)

        // Asked while the files are still away, so it waits for the first.
        let secondDownload = storage.download(package)
        let secondReading = Task { for try await _ in secondDownload {} }
        // Every fetch is let go, so that a second fetch, were there one,
        // would end as well, and the test fail rather than wait.
        fetches.letGoOfEveryFetch()
        try await firstReading.value
        try await secondReading.value

        XCTAssertFalse(SyncPlaceholder.filesAreAway(package.url), "the first fetch brought the files")
        XCTAssertEqual(fetches.askedBooks, [book.id], "the second download fetched a book whose files were here")
        XCTAssertEqual(storage.state(of: package), .local, "no fetch's state is left on a book that is whole")
    }

    // MARK: - A feed item removed by sync

    /// A feed item another device removed is removed the way a person's
    /// removal does it, Delete Download: the item becomes not downloaded and
    /// its package stays while it holds the listener's bookmark. The plain
    /// package deletion that was used before takes the package whole.
    func testAFeedItemRemovedBySyncIsDeletedDownloadKeepingItsPackage() async throws {
        let world = try FeedTestWorld(self, label: "SyncFeedRemoval")
        await world.start()
        world.server.serve("/audio/1.m4a", FeedMediaFixtures.file(try FeedMediaFixtures.silentAAC(), mimeType: "audio/mp4"))
        let item = FeedXML.Item(
            guid: "ep-1", title: "Episode One", published: world.day(-1),
            enclosure: world.server.url("/audio/1.m4a").absoluteString, enclosureType: "audio/mp4"
        )
        world.server.serve("/feed.xml", .feed(FeedXML.rss(items: [item])))
        let feed = try await world.subscribe("/feed.xml")
        world.center.download("guid:ep-1", of: feed.id)
        let book = try await downloadedBook(world, feed: feed, item: "guid:ep-1")
        // The listener's own bookmark keeps the package past the file.
        world.library.updateBook(id: book.id) {
            $0.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 5, label: "mine")]
        }
        let kept = try XCTUnwrap(world.library.bookByID(book.id))

        let key = SyncKey.book(book.id, .presence)
        let applied = await world.library.applySync(removal(of: [book.id], keys: [key]))

        XCTAssertTrue(applied.contains(key))
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: kept.tmbDirectory.path),
            "the package, which holds the listener's bookmark, is kept"
        )
        let state = world.center.store.record(of: feed.id)?.item("guid:ep-1")?.state
        XCTAssertNil(state?.bookID, "the item is not downloaded now")
    }

    // MARK: - Busy books

    /// A book being transcribed is not removed, and its key is not applied.
    func testABookBeingTranscribedIsNotRemoved() async throws {
        keepDeletionsOutOfTheTrash()
        let book = try makePlaceholder("Transcribing")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let transcriptions = TranscribedBooks.shared
        let before = transcriptions.transcribingBookID
        addTeardownBlock { @MainActor in transcriptions.setTranscribing(before) }
        transcriptions.setTranscribing(book.id)
        let key = SyncKey.book(book.id, .presence)

        let applied = await library.applySync(removal(of: [book.id], keys: [key]))

        XCTAssertNotNil(library.bookByID(book.id))
        XCTAssertFalse(applied.contains(key))
    }

    /// A book that is open here is not removed, and its window stays: another
    /// device's removal waits, where the listener's own would close it (B273).
    func testAnOpenBookIsNeitherRemovedNorClosed() async throws {
        keepDeletionsOutOfTheTrash()
        let book = try makePlaceholder("Open")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        library.openBookIDs = [book.id]
        library.readerCloser = { _ in XCTFail("the window was closed") }
        let key = SyncKey.book(book.id, .presence)

        let applied = await library.applySync(removal(of: [book.id], keys: [key]))

        XCTAssertNotNil(library.bookByID(book.id))
        XCTAssertFalse(applied.contains(key))
    }

    /// A book being edited with Edit Text is not removed, and its key is not applied.
    func testABookBeingTextEditedIsNotRemoved() async throws {
        keepDeletionsOutOfTheTrash()
        let book = try makePlaceholder("Text Editing")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let sessions = BookTextEditSessions()
        library.textEditSessions = sessions
        let fingerprint = FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: "")
        sessions.begin(book.id, BookTextEditSessions.Session(
            baseline: BookTextBaseline(source: nil, cache: fingerprint), report: { _, _ in }
        ))
        addTeardownBlock { sessions.end(book.id) }
        let key = SyncKey.book(book.id, .presence)

        let applied = await library.applySync(removal(of: [book.id], keys: [key]))

        XCTAssertNotNil(library.bookByID(book.id))
        XCTAssertFalse(applied.contains(key))
    }
}
