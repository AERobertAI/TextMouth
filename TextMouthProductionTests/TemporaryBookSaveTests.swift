import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What the saves of a test asked and told, and the test's answer.
@MainActor
private final class SaveTalk {
    /// Whether a book is saved although the library has a copy of the same file.
    var keepsBoth = false
    /// The titles of the library's books that a save asked about.
    private(set) var askedAbout: [String] = []
    /// Why saves failed.
    private(set) var reasons: [String] = []

    /// What a registry asks and tells through this object.
    var dialogs: TemporaryBookSaveDialogs {
        TemporaryBookSaveDialogs(
            keepsBoth: { [self] _, existing in
                askedAbout.append(existing.title)
                return keepsBoth
            },
            tellsFailure: { [self] _, reason in reasons.append(reason) }
        )
    }
}

/// Save to Library (FR131): a temporary book becomes a book of the library with everything that was done in it. A save that
/// fails leaves both as they were, and one that TextMouth's end cut off leaves the book in one of the two places.
final class TemporaryBookSaveTests: TemporaryBookTestCase {
    private var subscriptions = Set<AnyCancellable>()
    /// What the library's folder held before the test.
    private var before: Set<String> = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        before = try inLibraryFolder()
    }

    override func tearDownWithError() throws {
        // Whatever a save brought there goes, in a list or not.
        for name in try inLibraryFolder().subtracting(before) {
            try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(name))
        }
        try super.tearDownWithError()
    }

    /// The names of what lies in the library's folder.
    private func inLibraryFolder() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path))
    }

    /// The names of the packages in the library's folder that are of the book `id`.
    private func packages(of id: UUID) throws -> [String] {
        try inLibraryFolder().filter { $0.hasSuffix("-\(id.uuidString.lowercased()).tmb") }
    }

    /// The notes of the bookmarks of `book`, in the order of their numbers.
    private func notes(of book: Book?) -> [String] {
        (book?.bookmarks ?? []).sorted { $0.number < $1.number }.map(\.label)
    }

    /// The listener's library, as a model that starts nothing by itself.
    @MainActor
    private func makeLibrary() -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        addTeardownBlock { @MainActor in library.importOperationQueue.stepObserver = nil }
        return library
    }

    /// A registry whose books are saved to `library`, as the app's are, and what its saves ask and tell.
    @MainActor
    private func makeSessions(savingTo library: LibraryViewModel) -> (TemporaryBookSessions, SaveTalk) {
        let sessions = TemporaryBookSessions()
        let talk = SaveTalk()
        sessions.saveBooks(to: library)
        sessions.dialogs = talk.dialogs
        sessions.takesAlong = PhoneFileEditorDrafts.shared.takeDrafts(ofBook:from:)
        return (sessions, talk)
    }

    // MARK: - A save that works

    /// The book comes into the library with its ID, its place and its bookmark, in the index on the disk, and its
    /// reader turns to it. The file it was opened from stays as it is, and the private copy goes once its last reader
    /// has closed.
    @MainActor
    func testTheBookBecomesTheLibrarysWithWhatWasDoneInIt() async throws {
        let source = try note()
        let files = try ItemOnDisk.all(in: sources)
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        var told: [UUID] = []
        sessions.saves.sink { told.append($0) }.store(in: &subscriptions)

        let owner = try TemporaryBook.make(from: source)
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let reader = openReader(on: owner.imported.book, in: own)
        await waitForReaderToLoadYielding(reader)
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 4, label: "the second ferry"))
        own.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: 9))
        XCTAssertTrue(sessions.isChanged(id))

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let row = try XCTUnwrap(library.bookByID(id))
        XCTAssertTrue(row.belongsToSharedLibrary)
        XCTAssertEqual(notes(of: row), ["the second ferry"])
        XCTAssertEqual(row.readingPosition?.characterOffset, 9)
        XCTAssertTrue(row.tmbDirectory.path.hasPrefix(TextMouthPaths.libraryDir.path + "/"))
        XCTAssertFalse(try MarkdownCacheService.loadFromCache(for: row).chapters.isEmpty)
        let index = try String(contentsOf: TextMouthPaths.libraryIndexFile, encoding: .utf8)
        XCTAssertTrue(index.contains(id.uuidString), "the row was not on the disk before the private copy could go")
        XCTAssertEqual(notes(of: try row.asStored()), ["the second ferry"])

        XCTAssertEqual(told, [id])
        XCTAssertTrue(reader.libraryViewModel === library)
        XCTAssertTrue(reader.book.belongsToSharedLibrary)
        XCTAssertFalse(own.isBookOpenNow(id))
        XCTAssertFalse(sessions.holds(id))
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        XCTAssertTrue(isThere(folder), "a reader still has the private copy open")
        XCTAssertFalse(isThere(folder.appendingPathComponent(TemporaryBookSessions.changedMarkName)))
        reader.close()
        sessions.readerClosed(ofBook: id)
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
        XCTAssertEqual(try ItemOnDisk.all(in: sources), files)
        // Saved once, it is saved: another save copies nothing, and there is no temporary book left to copy.
        let again = await sessions.save(id)
        XCTAssertTrue(again)
        let copied = await library.saveTemporaryBook(id, sessions: sessions)
        XCTAssertFalse(copied)
        XCTAssertEqual(library.library.books.map(\.id), [id])
        XCTAssertEqual(try packages(of: id).count, 1)
    }

    /// A recording that plays goes on in the same reader, from the library's file, with its sleep timer and the media
    /// keys. From then on listening counts for the statistics, and what the listener does goes into the library's book and
    /// no longer into the private copy. Once the reader closes, the copy goes.
    @MainActor
    func testARecordingGoesOnInTheSameReader() async throws {
        let world = try makeIntegrationWorld("TemporarySavePlaying")
        let (sessions, talk) = makeSessions(savingTo: world.library)
        let owner = try TemporaryBook.make(from: track("Long Evening.wav", seconds: 60))
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let timer = SleepTimerService(userDefaults: makeSandboxedPreferences("TemporarySaveTimer"), registry: SleepTimerRegistry())
        let reader = world.openReader(for: owner.imported.book, in: own, nowPlaying: media, sleepTimer: timer)
        await waitForReaderToLoadYielding(reader)
        reader.playOrResume()
        let played = await eventually(timeout: 30) { reader.isPlaybackActivelyAdvancing && reader.audioPlaybackService.loadedURL != nil }
        XCTAssertTrue(played, "the book never played")
        reader.startSleepTimer(duration: .minutes(20))
        XCTAssertFalse(reader.readingStatsService.hasActiveSession, "a temporary book is counted nowhere")

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let row = try XCTUnwrap(world.library.bookByID(id))
        XCTAssertTrue(reader.libraryViewModel === world.library)
        XCTAssertFalse(reader.hasClosed)
        XCTAssertTrue(reader.isPlaybackActivelyAdvancing)
        let file = row.bookFileURL.resolvingSymlinksInPath()
        let plays = await eventually(timeout: 30) {
            reader.audioPlaybackService.isPlaying && reader.audioPlaybackService.loadedURL?.resolvingSymlinksInPath() == file
        }
        XCTAssertTrue(plays, "plays \(reader.audioPlaybackService.loadedURL?.path ?? "nothing")")
        XCTAssertTrue(timer.isActive)
        XCTAssertEqual(timer.ownerID, reader.readerID)
        XCTAssertEqual(media.activeOwnerID, reader.readerID)
        XCTAssertTrue(reader.readingStatsService.hasActiveSession, "the listening didn't count")
        XCTAssertFalse(own.isBookOpenNow(id))

        XCTAssertNotNil(reader.addBookmark(at: TextPlace(chapter: 0, offset: 0), label: "after the save"))
        XCTAssertEqual(notes(of: world.library.bookByID(id)), ["after the save"])
        XCTAssertEqual(notes(of: own.bookByID(id)), [])
        XCTAssertTrue(isThere(folder))
        reader.close()
        sessions.readerClosed(ofBook: id)
        XCTAssertFalse(timer.isActive)
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
    }

    /// The speech of a text isn't stopped or begun anew, and nothing is loaded again: the text, the place and the headings
    /// stay as they are. Speech is marked as under way without a voice, as `ReaderRefreshTests` does, so a stop or a new
    /// start would change the mark. Then the library edits the book, and the reader follows, as any reader of the library.
    @MainActor
    func testSpeechGoesOnAndNothingIsLoadedAgain() async throws {
        let world = try makeIntegrationWorld("TemporarySaveSpeech")
        let (sessions, talk) = makeSessions(savingTo: world.library)
        let owner = try TemporaryBook.make(from: note())
        let id = try XCTUnwrap(sessions.begin(owner))
        let reader = world.openReader(for: owner.imported.book, in: try XCTUnwrap(sessions.library(ofBook: id)))
        await waitForReaderToLoadYielding(reader)
        reader.navigateTo(chapterIndex: 0, characterOffset: 6)
        var loadingStates: [Bool] = []
        reader.$isLoading.dropFirst().sink { loadingStates.append($0) }.store(in: &subscriptions)
        let generation = reader.chapterPlaybackGeneration
        reader.speechService.isSpeaking = true
        defer { reader.speechService.isSpeaking = false }

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        XCTAssertTrue(reader.speechService.isSpeaking, "the speech was stopped")
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation, "the speech was begun anew")
        XCTAssertEqual(reader.currentCharacterOffset, 6)
        XCTAssertEqual(loadingStates, [])
        XCTAssertEqual(world.library.bookByID(id)?.readingPosition?.characterOffset, 6)
        XCTAssertEqual(reader.book.filePath, world.library.bookByID(id)?.filePath)

        world.library.updateBookMetadata(
            Book.MetadataEdit(opened: [.title: reader.book.title], saved: [.title: "Harbour Notes, Revised"]), of: id
        )
        XCTAssertEqual(reader.book.title, "Harbour Notes, Revised")
    }

    /// The formatted text takes its next pages from the library's copy, whose text an edit can change from then on, and
    /// not from the private one, which goes with the reader.
    @MainActor
    func testTheFormattedTextReadsTheLibrarysFilesNext() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let page = try write("<html><head><title>Harbour</title></head><body><p>The <b>tide</b> turns.</p></body></html>", to: "Harbour.html")
        let owner = try TemporaryBook.make(from: page)
        let id = try XCTUnwrap(sessions.begin(owner))
        let reader = openReader(on: owner.imported.book, in: try XCTUnwrap(sessions.library(ofBook: id)))
        await waitForReaderToLoadYielding(reader)
        let formatted = FormattedTextCoordinator()
        formatted.follow(reader)
        var source = await formatted.reader?.ownMarkup?.files.source
        XCTAssertEqual(source?.fileURL, owner.imported.book.bookFileURL)

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let row = try XCTUnwrap(library.bookByID(id))
        source = await formatted.reader?.ownMarkup?.files.source
        XCTAssertEqual(source?.fileURL, row.bookFileURL)
        XCTAssertEqual(source?.home, .shared)
        // The private content.md is gone, so only the library's can answer.
        try FileManager.default.removeItem(at: MarkdownCacheService.cacheURL(for: owner.imported.book))
        let chapter = try XCTUnwrap(reader.content?.chapters.first)
        let structure = await formatted.reader?.structure?(0, chapter)
        XCTAssertNotNil(structure, "the structure was looked for in the private copy")
    }

    /// A book that is saved while its reader still loads it is read from the library's copy in the end, and opens at its
    /// place.
    @MainActor
    func testABookThatStillLoadsOpensFromTheLibrary() async throws {
        let world = try makeIntegrationWorld("TemporarySaveLoading")
        let (sessions, talk) = makeSessions(savingTo: world.library)
        let owner = try TemporaryBook.make(from: note())
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        own.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: 9))
        let loads = DispatchQueue(label: "TemporaryBookSaveTests.loads")
        loads.suspend()
        let reader = world.openReader(for: try XCTUnwrap(own.bookByID(id)), in: own, loadQueue: loads)
        let saved = await sessions.save(id)
        XCTAssertTrue(reader.isLoading)
        loads.resume()
        XCTAssertTrue(saved, "\(talk.reasons)")
        await waitForReaderToLoadYielding(reader)
        XCTAssertNil(reader.errorMessage)
        XCTAssertTrue(reader.libraryViewModel === world.library)
        XCTAssertEqual(reader.currentCharacterOffset, 9)
        XCTAssertEqual(reader.content?.chapters.first?.text.hasPrefix("The tide turns"), true)
        XCTAssertEqual(world.library.bookByID(id)?.readingPosition?.characterOffset, 9)
    }

    /// A library in a cloud folder hears nothing of a temporary book: its reader opens the private files as they are,
    /// records no cloud state, and makes no working copy of a recording. Once the book is saved there, its reader knows
    /// that a file of it can be in the cloud.
    @MainActor
    func testALibraryInTheCloudHearsOfTheBookOnceItIsSaved() async throws {
        let world = try makeIntegrationWorld("TemporarySaveCloud")
        let (sessions, talk) = makeSessions(savingTo: world.library)
        let owner = try TemporaryBook.make(from: tracks())
        let id = try XCTUnwrap(sessions.begin(owner))
        let storage = FakeBookCloudStorage(location: .cloud(.dropbox))
        storage.setState(.inCloud, of: id)
        let (states, copies) = (BookCloudStates(), try makeSandboxDirectory("TemporarySaveCloudCopies"))
        let reader = world.openReader(
            for: owner.imported.book, in: try XCTUnwrap(sessions.library(ofBook: id)),
            cloud: ReaderCloudServices(storage: storage, states: states, workingCopies: ReaderWorkingCopies(folder: copies))
        )
        await waitForReaderToLoadYielding(reader)
        XCTAssertNotNil(reader.content)
        XCTAssertNil(reader.cloudPhase)
        XCTAssertNil(reader.cloudProvider)
        XCTAssertNil(states.state(of: id))
        XCTAssertEqual(states.libraryLocation, .local)
        XCTAssertEqual(storage.downloadsStarted, [])
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: copies.path)) ?? [], [])

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let knows = await eventually { reader.cloudProvider == .dropbox }
        XCTAssertTrue(knows)
    }

    /// A locked book that its reader has unlocked stays unlocked there, as the library's file, which is the same one, and
    /// is locked again once the reader closes. Its password is remembered nowhere.
    @MainActor
    func testAnUnlockedBookStaysUnlocked() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let owner = try TemporaryBook.make(from: makeLockedPDF(holding: "The sluice gate opens at dawn."))
        let id = try XCTUnwrap(sessions.begin(owner))
        let reader = openReader(on: owner.imported.book, in: try XCTUnwrap(sessions.library(ofBook: id)))
        let isAsked = await eventually { reader.unlockPrompt != nil }
        XCTAssertTrue(isAsked)
        reader.submitUnlock(UnlockChoice(password: Secret("secret"), remember: false, removePassword: false))
        let opens = await eventually { reader.content != nil && !reader.isLoading }
        XCTAssertTrue(opens, reader.errorMessage ?? "")
        let before = owner.imported.book.bookFileURL
        let digest = try XCTUnwrap(UnlockedSources.nativeSourceDigest(for: before))

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let file = try XCTUnwrap(library.bookByID(id)).bookFileURL
        XCTAssertNotEqual(file, before)
        XCTAssertFalse(UnlockedSources.isUnlocked(before))
        XCTAssertTrue(UnlockedSources.isUnlocked(file))
        XCTAssertEqual(UnlockedSources.nativeSourceDigest(for: file), digest, "the copy was taken for another file")
        reader.loadContent()
        let opensAgain = await eventually { reader.content != nil && !reader.isLoading }
        XCTAssertTrue(opensAgain, reader.errorMessage ?? "")
        XCTAssertNil(reader.unlockPrompt)
        reader.close()
        XCTAssertFalse(UnlockedSources.isUnlocked(file))
        XCTAssertEqual(store.rememberedPasswords(), [])
    }

    /// A password that was set in the temporary book goes along. The library has the protected book alone, with a note that
    /// only the password opens, and no word of the text. The reader goes on, and the book is locked once it has closed.
    @MainActor
    func testAPasswordSetBeforeTheSaveGoesAlong() async throws {
        let restore = CredentialStores.use(InMemoryCredentialStore())
        defer { restore() }
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let reader = openReader(on: try XCTUnwrap(own.bookByID(id)), in: own)
        await waitForReaderToLoadYielding(reader)
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 4, label: "Ask the pilot"))
        let password = Secret("utility drawer 21")
        let isSet = await own.setPassword(of: id, changing: false, current: nil, password: password, remember: false)
        XCTAssertTrue(isSet.succeeded, isSet.message ?? "")

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let row = try XCTUnwrap(library.bookByID(id))
        XCTAssertEqual(row.protectionScheme, .sealed)
        XCTAssertEqual(try packages(of: id).count, 1)
        for (path, _) in try ItemOnDisk.all(in: row.tmbDirectory) {
            let file = row.tmbDirectory.appendingPathComponent(path)
            guard !file.isFolder else { continue }
            let content = try Data(contentsOf: file)
            for words in ["The tide turns", "Ask the pilot"] { XCTAssertNil(content.range(of: Data(words.utf8)), path) }
        }
        XCTAssertNotNil(reader.content)
        XCTAssertNil(reader.unlockPrompt)
        XCTAssertEqual(reader.bookmarks.map(\.label), ["Ask the pilot"])
        XCTAssertTrue(reader.canRemovePassword)
        reader.close()
        sessions.readerClosed(ofBook: id)
        XCTAssertTrue(row.isLocked)
        XCTAssertNoThrow(try SealedFile.unlock(row.bookFileURL, password: password))
    }

    /// A window that is closed while its book is saved waits for that save and has its result: one copy is made, whoever
    /// pressed Save to Library first.
    @MainActor
    func testTwoSavesAtOnceMakeOneBook() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let copies = LockedValue(0)
        let gate = DispatchSemaphore(value: 0)
        library.importOperationQueue.stepObserver = { step, _ in
            guard step == .copying else { return }
            copies.value += 1
            _ = gate.wait(timeout: .now() + 30)
        }

        let first = Task { await sessions.save(id) }
        let underWay = await eventually { sessions.isSaving(id) }
        XCTAssertTrue(underWay)
        XCTAssertTrue(sessions.asksBeforeClosingWindow(of: id), "its window would close, and the book be deleted, while it is saved")
        // Nothing takes the book away meanwhile, however its reader goes.
        sessions.readerClosed(ofBook: id)
        XCTAssertTrue(sessions.holds(id))
        let isAskedAgain = LockedValue(false)
        let second = Task { @MainActor in
            isAskedAgain.value = true
            return await sessions.save(id)
        }
        let waits = await eventually { isAskedAgain.value }
        XCTAssertTrue(waits)
        gate.signal()
        let results = await [first.value, second.value]

        XCTAssertEqual(results, [true, true], "\(talk.reasons)")
        XCTAssertEqual(copies.value, 1)
        XCTAssertFalse(sessions.isSaving(id))
        XCTAssertEqual(library.library.books.map(\.id), [id])
        XCTAssertEqual(try packages(of: id).count, 1)
    }

    // MARK: - What the library has already

    /// The library has a copy of the same file, so a save asks whether to keep both, where the listener is and before it
    /// copies anything. Cancel leaves the book temporary with what was done in it, and the library as it was. Keep Both
    /// saves the book beside the library's, each with its own bookmarks.
    @MainActor
    func testTheLibrarysCopyOfTheSameFileIsAskedAbout() async throws {
        let source = try note()
        let library = makeLibrary()
        let theirs = try FileImportService.importFile(from: source, toFolder: shelf)
        library.library.books.append(theirs)
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: source)))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: "mine"))
        let folder = try inLibraryFolder()

        let cancelled = await sessions.save(id)
        XCTAssertFalse(cancelled)
        XCTAssertEqual(talk.askedAbout, [theirs.title])
        XCTAssertEqual(talk.reasons, [], "a Cancel is no failure")
        XCTAssertNil(library.importDecisions.current, "the library's own question needs a Library window")
        XCTAssertTrue(sessions.holds(id))
        XCTAssertEqual(library.library.books.map(\.id), [theirs.id])
        XCTAssertEqual(notes(of: own.bookByID(id)), ["mine"])
        XCTAssertEqual(try inLibraryFolder(), folder)

        talk.keepsBoth = true
        let kept = await sessions.save(id)
        XCTAssertTrue(kept, "\(talk.reasons)")
        XCTAssertFalse(sessions.holds(id))
        XCTAssertEqual(library.library.books.map(\.id), [theirs.id, id])
        XCTAssertEqual(notes(of: library.bookByID(id)), ["mine"])
        XCTAssertEqual(notes(of: library.bookByID(theirs.id)), [])
    }

    /// The library kept the package of a book that the listener took out of it alone. An import of the same file takes
    /// that package back. A save must not: it holds nothing of what was done in the temporary book.
    @MainActor
    func testAPackageThatTheLibraryKeptIsNotTakenBack() async throws {
        let source = try note()
        let library = makeLibrary()
        let kept = try FileImportService.importFile(from: source, toFolder: shelf)
        library.library.books.append(kept)
        library.removeBooksFromLibraryOnly([kept])
        XCTAssertTrue(RemovedFromLibraryMarker.retires(kept), "the package was not kept as the test needs")
        let files = try ItemOnDisk.all(in: kept.tmbDirectory)
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: source)))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: "mine"))

        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        XCTAssertEqual(talk.askedAbout, [], "the library lists no such book")
        XCTAssertEqual(library.library.books.map(\.id), [id])
        XCTAssertEqual(notes(of: library.bookByID(id)), ["mine"])
        XCTAssertEqual(try ItemOnDisk.all(in: kept.tmbDirectory), files)
    }

    // MARK: - A save that fails

    /// A library that is away, or whose index can't be written, takes no book. The listener hears why, without the name
    /// that a package has on the disk, the book stays temporary, and nothing of it stays in the library's folder. Once
    /// the index can be written, the next save works.
    @MainActor
    func testALibraryThatCannotTakeTheBookSaysWhy() async throws {
        _ = cleanSharedFailureCenter()
        let away = makeLibrary()
        away.noteDataDirectoryUnavailable(.driveNotConnected(volume: "Spare Disk", folder: "/Volumes/Spare Disk/TextMouth"))
        let (sessions, talk) = makeSessions(savingTo: away)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        var saved = await sessions.save(id)
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.reasons, [away.reasonIndexWasNotSaved])

        let library = makeLibrary()
        sessions.saveBooks(to: library)
        let obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
        defer { obstruction.clear() }
        saved = await sessions.save(id)
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.reasons.count, 2)
        XCTAssertFalse(talk.reasons.contains { $0.contains(".tmb") }, "\(talk.reasons)")
        XCTAssertEqual(library.library.books.map(\.id), [])
        XCTAssertEqual(try inLibraryFolder(), before)
        XCTAssertTrue(sessions.holds(id))

        obstruction.clear()
        saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        XCTAssertEqual(library.library.books.map(\.id), [id])
    }

    /// A book that nobody changed has no mark, and the next start clears it away. While it is saved it has one, since the
    /// listener wants to keep it. A save that fails takes the mark away again, except from a book that was changed.
    @MainActor
    func testABookHasItsMarkWhileItIsSaved() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let mark = try XCTUnwrap(own.home.directory).appendingPathComponent(TemporaryBookSessions.changedMarkName)
        for isChanged in [false, true] {
            if isChanged { XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2)) }
            XCTAssertEqual(isThere(mark), isChanged)
            let wasMarked = LockedValue(false)
            library.importOperationQueue.stepObserver = { _, _ in
                wasMarked.value = FileManager.default.fileExists(atPath: mark.path)
                throw CocoaError(.fileWriteOutOfSpace)
            }
            let saved = await sessions.save(id)
            XCTAssertFalse(saved)
            XCTAssertTrue(wasMarked.value, "a crash during the save would have lost the book")
            XCTAssertEqual(isThere(mark), isChanged)
            XCTAssertEqual(sessions.isChanged(id), isChanged)
        }
        XCTAssertEqual(talk.reasons.count, 2)
        sessions.endAll()
    }

    // MARK: - While the book is worked on

    /// What works on the book writes into the private copy, so a save waits for the listener to let it finish: it says what
    /// it is before it asks or copies anything. Work that begins while the copy is made leaves no copy behind.
    @MainActor
    func testABookIsNotSavedWhileSomethingWorksOnIt() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let source = try note()
        library.library.books.append(try FileImportService.importFile(from: source, toFolder: shelf))
        talk.keepsBoth = true
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: source)))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let folder = try inLibraryFolder()

        let activity = own.audioEditActivity
        let editing = activity.lease(id)
        var saved = await sessions.save(id)
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.askedAbout, [], "a question was asked that no answer could help")
        editing.end()

        let begun = LockedValue<AudioEditActivity.Lease?>(nil)
        library.importOperationQueue.stepObserver = { step, _ in
            guard step == .copying else { return }
            begun.value = activity.lease(id)
        }
        saved = await sessions.save(id)
        library.importOperationQueue.stepObserver = nil
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.reasons, [RecentlyDeletedWording.busy, RecentlyDeletedWording.busy])
        XCTAssertNil(library.bookByID(id))
        XCTAssertEqual(try inLibraryFolder(), folder)
        XCTAssertTrue(sessions.holds(id))

        begun.value?.end()
        saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        XCTAssertEqual(try packages(of: id).count, 1)
    }

    /// The listener has the book's text open in another app. What they save there while the library's copy is made is in the
    /// copy that the library keeps, and VoiceOver says with the save that Edit Text has stopped, since the other app still
    /// has the old file.
    @MainActor
    func testATextThatIsEditedDuringTheSaveComesAlong() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let book = try XCTUnwrap(own.bookByID(id))
        let editor = EditorRecorder().textEditor(of: own.textEditSessions, preferences: makeSandboxedPreferences("Temporary Text"))
        editor.files.temporaryBooks = sessions
        own.bookTextEditor = { editor }
        defer { editor.endAll() }
        await editor.edit(book, choosingApp: false, in: own, from: nil)
        XCTAssertTrue(own.textEditSessions.isEditing(id))
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let copies = LockedValue(0)
        let file = MarkdownCacheService.cacheURL(for: book)
        let text = "The night ferry waits for nobody."
        library.importOperationQueue.stepObserver = { step, _ in
            guard step == .copying else { return }
            copies.value += 1
            if copies.value == 1 { try Data(text.utf8).write(to: file, options: .atomic) }
        }
        let saved = await sessions.save(id)
        XCTAssertTrue(saved, "\(talk.reasons)")
        XCTAssertEqual(copies.value, 2)
        let row = try XCTUnwrap(library.bookByID(id))
        XCTAssertNotNil(try row.asStored().editedText)
        XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8), text)
        XCTAssertFalse(try MarkdownCacheService.loadFromCache(for: row).chapters.isEmpty)
        XCTAssertEqual(try packages(of: id).count, 1)
        XCTAssertFalse(own.textEditSessions.isEditing(id))
        XCTAssertEqual(announcements.messages.last, SentenceWording.joined([
            TemporaryBookWording.saved, BookTextEditWording.stoppedBookReplaced(bookTitle: book.title),
        ]))
    }

    /// Something writes into the package each time it is copied. No copy of a book that changes under the copy is kept, and
    /// after the third the listener hears why.
    @MainActor
    func testABookThatKeepsChangingIsNotSaved() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let text = MarkdownCacheService.cacheURL(for: try XCTUnwrap(sessions.library(ofBook: id)?.bookByID(id)))
        let copies = LockedValue(0)
        library.importOperationQueue.stepObserver = { step, _ in
            guard step == .copying else { return }
            copies.value += 1
            // The same bytes, in a new file.
            try Data(contentsOf: text).write(to: text, options: .atomic)
        }
        let saved = await sessions.save(id)
        XCTAssertFalse(saved)
        XCTAssertEqual(copies.value, 3)
        XCTAssertEqual(talk.reasons, [TemporaryBookWording.changedWhileSaving])
        XCTAssertEqual(try inLibraryFolder(), before)
        XCTAssertTrue(sessions.holds(id))
    }

    // MARK: - Quitting

    /// Save to Library as TextMouth quits: a save that fails says why, and TextMouth stays open with the book. The next
    /// quit asks again, and goes on once the library has the book.
    @MainActor
    func testAQuitSavesTheBookFirst() async throws {
        let library = makeLibrary()
        let (sessions, talk) = makeSessions(savingTo: library)
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: note())))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: "the tide"))
        let (questions, quits) = (LockedValue(0), LockedValue(0))
        let quit = TemporaryBookQuitReview(sessions: sessions) { _, _, _ in
            questions.value += 1
            return .save
        }

        library.importOperationQueue.stepObserver = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertTrue(quit.holdQuit { quits.value += 1 })
        await quit.review?.value
        XCTAssertEqual([questions.value, quits.value, talk.reasons.count], [1, 0, 1])
        XCTAssertTrue(sessions.holds(id))
        XCTAssertNil(library.bookByID(id))

        library.importOperationQueue.stepObserver = nil
        XCTAssertTrue(quit.holdQuit { quits.value += 1 })
        await quit.review?.value
        XCTAssertEqual([questions.value, quits.value, talk.reasons.count], [2, 1, 1])
        XCTAssertEqual(notes(of: library.bookByID(id)), ["the tide"])
        XCTAssertFalse(quit.holdQuit {}, "the quit that goes on was held again")
        sessions.endForTermination()
        XCTAssertFalse(isThere(try XCTUnwrap(own.home.directory)))
        XCTAssertEqual(try packages(of: id).count, 1)
    }

    // MARK: - A save that was cut off

    /// Where a save is when TextMouth ends without a word.
    private enum CutOff: CaseIterable {
        /// Nothing of the copy is in the library yet.
        case beforeTheCopy
        /// The copy is in the library's folder, and its row isn't in the index.
        case beforeTheRow
        /// The library has the book, and the private copy is still there with its mark.
        case beforeTheEnd
    }

    /// Does for the temporary book `id`, which is open in `sessions`, what a save into `library` does before `point`.
    @MainActor
    private func beginSave(of id: UUID, in sessions: TemporaryBookSessions, into library: LibraryViewModel, until point: CutOff) throws {
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        // The mark that a book has while it is saved.
        sessions.noteChanged(id)
        try own.home.waitForSaves()
        guard point != .beforeTheCopy else { return }
        let package = try XCTUnwrap(own.home.package)
        let copy = try FileImportService.importTMBPackageWithReport(from: package, alwaysCopies: true).book
        if point == .beforeTheEnd { try library.listOnceSaved(copy) }
    }

    /// The next start of TextMouth after an end without a word, as far as the temporary book in `folder` goes: the index is
    /// read and repaired, and then the books that were left come back.
    @MainActor
    private func startAgain(with folder: URL) async -> (LibraryViewModel, TemporaryBookSessions, SaveTalk) {
        // No write of the library before lands in this one's index.
        LibraryPersistenceService.flushPendingSave()
        let library = makeLibrary()
        library.readerOpener = { _ in }
        library.loadLibraryIndex()
        let (sessions, talk) = makeSessions(savingTo: library)
        await library.bringBackTemporaryBooks(TemporaryBookSessions.changedBooksLeft().filter {
            $0.imported.book.home.directory?.lastPathComponent == folder.lastPathComponent
        }, sessions: sessions)
        return (library, sessions, talk)
    }

    /// TextMouth ends during a save, at each point of it, with a copy of the same file in the library and without one.
    /// The next start finds the book in one place, the library once it has the book's row and the temporary books
    /// before, with all that was done in it, the last bookmark included, which the copy lacks, and an edit that the iPhone's
    /// editor kept unsaved. From there it can be saved.
    @MainActor
    func testASaveThatWasCutOffLeavesTheBookInOnePlace() async throws {
        for (round, hasCopy) in [false, true].enumerated() {
            for (number, point) in CutOff.allCases.enumerated() {
                let story = "\(point), \(hasCopy ? "beside a copy" : "alone")"
                let source = try write("The tide turns at \(round), and the ferry waits until \(number).", to: "Ferry \(round) \(number).txt")
                let first = makeLibrary()
                first.loadLibraryIndex()
                if hasCopy { try first.listOnceSaved(FileImportService.importFile(from: source, toFolder: shelf)) }
                let (sessions, _) = makeSessions(savingTo: first)
                let owner = try TemporaryBook.make(from: source)
                let folder = try directory(of: owner.imported.book)
                addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
                let id = try XCTUnwrap(sessions.begin(owner))
                let own = try XCTUnwrap(sessions.library(ofBook: id))
                XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: "before"))
                try beginSave(of: id, in: sessions, into: first, until: point)
                XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 5, label: "meanwhile"))
                let drafts = PhoneFileEditorDrafts.shared
                addTeardownBlock { drafts.remove(.bookText(id), waiting: true) }
                XCTAssertNil(drafts.forHome(own.home).keepNow("Unsaved words.", openedDigest: "opened", for: .bookText(id)))
                try own.home.waitForSaves()

                let (library, next, talk) = await startAgain(with: folder)
                TemporaryBook.waitForRemovals()
                // Without a copy of the same file, a launch lists a package that it finds without a row.
                let isListed = point == .beforeTheEnd || (point == .beforeTheRow && !hasCopy)
                XCTAssertEqual(library.bookByID(id) != nil, isListed, story)
                XCTAssertEqual(next.holds(id), !isListed, story)
                XCTAssertEqual(isThere(folder), !isListed, story)
                XCTAssertEqual(try packages(of: id).count, isListed ? 1 : 0, story)
                XCTAssertEqual(notes(of: library.bookByID(id) ?? next.library(ofBook: id)?.bookByID(id)), ["before", "meanwhile"], story)

                talk.keepsBoth = true
                if !isListed {
                    let saved = await next.save(id)
                    XCTAssertTrue(saved, "\(story): \(talk.reasons)")
                }
                XCTAssertEqual(library.library.books.filter { $0.id == id }.count, 1, story)
                XCTAssertEqual(notes(of: library.bookByID(id)), ["before", "meanwhile"], story)
                let draft = await drafts.draft(for: .bookText(id))
                XCTAssertEqual(draft, PhoneFileEditorDraft(text: "Unsaved words.", openedDigest: "opened"), story)
                XCTAssertEqual(try packages(of: id).count, 1, story)
                TemporaryBook.waitForRemovals()
                XCTAssertFalse(isThere(folder), story)
            }
        }
    }

    /// The library's copy of a cut-off save was opened before the private copy was settled, as on a Mac whose temporary
    /// books couldn't be read at one start. What the listener did in the library's book since isn't laid aside for the
    /// older state.
    @MainActor
    func testTheLibrarysBookCountsOnceItWasOpened() async throws {
        let first = makeLibrary()
        first.loadLibraryIndex()
        let (sessions, _) = makeSessions(savingTo: first)
        let owner = try TemporaryBook.make(from: note())
        let folder = try directory(of: owner.imported.book)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        own.markBookOpened(id)
        try beginSave(of: id, in: sessions, into: first, until: .beforeTheEnd)
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 5, label: "older"))
        try own.home.waitForSaves()
        // A record keeps its dates to the second.
        try await Task.sleep(for: .seconds(1.1))
        first.markBookOpened(id)
        XCTAssertTrue(first.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 7, label: "newer"))
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(first.library))

        let (library, next, _) = await startAgain(with: folder)
        XCTAssertEqual(notes(of: library.bookByID(id)), ["newer"])
        XCTAssertFalse(next.holds(id))
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
    }

    // MARK: - Whole lives

    /// Bookmarks, moves of the place, saves that fail at a random step and ends without a word at a random point of a save,
    /// each followed by a new start, in random order, and at the end two saves at once, with a copy of the same file in the
    /// library or without one. Compared with a small model of the listener's work: after every step the book is in one
    /// place with all of it, and no package is left over.
    @MainActor
    func testRandomSavesFailuresAndStartsLeaveOneBookWithAllTheWork() async throws {
        var random = SystemRandomNumberGenerator()
        for round in 0..<8 {
            let hasCopy = Bool.random(using: &random)
            let source = try write("Round \(round) of the harbour.\n\nThe second ferry waits for the mail.", to: "Round \(round).txt")
            var library = makeLibrary()
            library.loadLibraryIndex()
            if hasCopy { try library.listOnceSaved(FileImportService.importFile(from: source, toFolder: shelf)) }
            var (sessions, talk) = makeSessions(savingTo: library)
            talk.keepsBoth = true
            let owner = try TemporaryBook.make(from: source)
            let folder = try directory(of: owner.imported.book)
            addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
            let id = try XCTUnwrap(sessions.begin(owner))
            // The model: the notes in order, and the place.
            var expectedNotes: [String] = []
            var expectedPlace: Int?
            var ends = 0
            var log = [hasCopy ? "beside a copy" : "alone"]

            for step in 0..<Int.random(in: 3...8, using: &random) {
                guard let own = sessions.library(ofBook: id) else { break }
                switch Int.random(in: 0..<4, using: &random) {
                case 0:
                    let note = "note \(step)"
                    XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: step, label: note))
                    expectedNotes.append(note)
                    log.append("bookmark")
                case 1:
                    let place = Int.random(in: 1...40, using: &random)
                    own.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: place))
                    expectedPlace = place
                    log.append("place")
                case 2:
                    let steps = [ImportStep.copying, .checkingPackage, .savingRecord, .publishing]
                    let failing = try XCTUnwrap(steps.randomElement(using: &random))
                    log.append("failed save at \(failing)")
                    library.importOperationQueue.stepObserver = { reached, _ in
                        if reached == failing { throw CocoaError(.fileWriteOutOfSpace) }
                    }
                    let failures = talk.reasons.count
                    let saved = await sessions.save(id)
                    library.importOperationQueue.stepObserver = nil
                    XCTAssertFalse(saved, "round \(round): \(log)")
                    XCTAssertEqual(talk.reasons.count, failures + 1, "round \(round): \(log)")
                    XCTAssertNil(library.bookByID(id), "round \(round): \(log)")
                default:
                    // The Mac opens a book by itself after two such ends in a row, and then leaves it alone.
                    guard ends < TemporaryBookSessions.reopeningLimit, let point = CutOff.allCases.randomElement(using: &random) else { continue }
                    ends += 1
                    log.append("ended \(point)")
                    try beginSave(of: id, in: sessions, into: library, until: point)
                    (library, sessions, talk) = await startAgain(with: folder)
                    talk.keepsBoth = true
                }
                try sessions.library(ofBook: id)?.home.waitForSaves()
                TemporaryBook.waitForRemovals()
                let listed = library.bookByID(id)
                XCTAssertEqual(sessions.holds(id), listed == nil, "round \(round): \(log)")
                XCTAssertEqual(isThere(folder), listed == nil, "round \(round): \(log)")
                XCTAssertEqual(try packages(of: id).count, listed == nil ? 0 : 1, "round \(round): \(log)")
                let row = try XCTUnwrap(listed ?? sessions.library(ofBook: id)?.bookByID(id), "round \(round): \(log)")
                XCTAssertEqual(notes(of: row), expectedNotes, "round \(round): \(log)")
                XCTAssertEqual(row.readingPosition?.characterOffset, expectedPlace, "round \(round): \(log)")
                // The record on the disk says the same, whoever has the book.
                LibraryPersistenceService.flushPendingSave()
                XCTAssertEqual(notes(of: try row.asStored()), expectedNotes, "round \(round): \(log)")
            }

            if sessions.holds(id) {
                let (open, last) = (sessions, talk)
                let saves = (0..<2).map { _ in Task { await open.save(id) } }
                for save in saves {
                    let isSaved = await save.value
                    XCTAssertTrue(isSaved, "round \(round): \(log): \(last.reasons)")
                }
            }
            XCTAssertEqual(library.library.books.filter { $0.id == id }.count, 1, "round \(round): \(log)")
            XCTAssertEqual(notes(of: library.bookByID(id)), expectedNotes, "round \(round): \(log)")
            XCTAssertEqual(library.bookByID(id)?.readingPosition?.characterOffset, expectedPlace, "round \(round): \(log)")
            XCTAssertEqual(try packages(of: id).count, 1, "round \(round): \(log)")
            TemporaryBook.waitForRemovals()
            XCTAssertFalse(isThere(folder), "round \(round): \(log)")
        }
    }
}
