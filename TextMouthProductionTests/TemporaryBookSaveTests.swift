import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase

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
        connect(sessions, to: library)
        sessions.dialogs = talk.dialogs
        return (sessions, talk)
    }

    /// Has the books of `sessions` saved to `library`.
    @MainActor
    private func connect(_ sessions: TemporaryBookSessions, to library: LibraryViewModel) {
        sessions.saver = { [weak sessions] id in
            guard let sessions else { return false }
            return await library.saveTemporaryBook(id, sessions: sessions)
        }
    }

    // MARK: - A save that works

    /// The book comes into the library with its ID, its place and its bookmark, in the index on the disk, and its
    /// reader is told to turn to it. The file it was opened from stays as it is, and the private copy goes once its
    /// last reader has closed.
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

        let saved = await sessions.save(id, goesOn: true)
        XCTAssertTrue(saved, "\(talk.reasons)")
        let row = try XCTUnwrap(library.bookByID(id))
        XCTAssertTrue(row.belongsToSharedLibrary)
        XCTAssertEqual(notes(of: row), ["the second ferry"])
        XCTAssertEqual(row.readingPosition?.characterOffset, 9)
        XCTAssertTrue(row.tmbDirectory.path.hasPrefix(TextMouthPaths.libraryDir.path + "/"))
        XCTAssertFalse(try MarkdownCacheService.loadFromCache(for: row).chapters.isEmpty)
        let index = try String(contentsOf: TextMouthPaths.libraryIndexFile, encoding: .utf8)
        XCTAssertTrue(index.contains(id.uuidString), "the row was not on the disk before the private copy could go")
        XCTAssertEqual(notes(of: Book(
            record: try BookInfo.load(from: row.tmbDirectory), filePath: row.filePath, folderPath: row.folderPath,
            tmbDirectoryName: row.tmbDirectoryName, home: .shared
        )), ["the second ferry"])

        XCTAssertEqual(told, [id])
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
        let again = await sessions.save(id, goesOn: true)
        XCTAssertTrue(again)
        let copied = await library.saveTemporaryBook(id, sessions: sessions)
        XCTAssertFalse(copied)
        XCTAssertEqual(library.library.books.map(\.id), [id])
        XCTAssertEqual(try packages(of: id).count, 1)
    }

    /// A book that plays in a window goes on playing after a save: its window's reader is told to give way, and the
    /// request to play waits for the reader that takes over. A save that closes the window leaves it alone, and leaves no
    /// such request, which would start the book the next time anybody opened it.
    @MainActor
    func testAPlayingBookGoesOnInItsWindowUnlessTheSaveClosesIt() async throws {
        let world = try makeIntegrationWorld("TemporarySavePlaying")
        let (sessions, talk) = makeSessions(savingTo: world.library)
        for goesOn in [true, false] {
            // Two lengths, so that the library doesn't take the second book for the first and ask about it.
            let owner = try TemporaryBook.make(from: track("Long Evening \(goesOn).wav", seconds: goesOn ? 30 : 31))
            let id = try XCTUnwrap(sessions.begin(owner))
            let reader = world.openReader(for: owner.imported.book, in: try XCTUnwrap(sessions.library(ofBook: id)))
            // A window's reader can show another book in its window; it is never asked to for a book that keeps its ID.
            var shown: [UUID] = []
            reader.nextBookWindowSwitcher = { shown.append($0) }
            await waitForReaderToLoadYielding(reader)
            reader.playOrResume()
            let played = await eventually(timeout: 30) { reader.isPlaybackActivelyAdvancing }
            XCTAssertTrue(played, "the book never played")

            let saved = await sessions.save(id, goesOn: goesOn)
            XCTAssertTrue(saved, "\(talk.reasons)")
            XCTAssertNotNil(world.library.bookByID(id))
            XCTAssertEqual(reader.hasSwitchedWindow, goesOn)
            XCTAssertEqual(reader.windowSwitchRequests.consume(for: id) != nil, goesOn)
            XCTAssertEqual(shown, [], "goes on: \(goesOn)")
            XCTAssertEqual(world.autoplayRequests.hasRequest(for: id), goesOn)
            world.autoplayRequests.discard(for: id)
            reader.close()
            sessions.readerClosed(ofBook: id)
        }
    }

    /// A window that is closed while its book is saved waits for that save and has its result: one copy is made, and the
    /// window goes at the end, whoever pressed Save to Library first.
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

        let first = Task { await sessions.save(id, goesOn: true) }
        let underWay = await eventually { sessions.isSaving(id) }
        XCTAssertTrue(underWay)
        XCTAssertTrue(sessions.goesOnAfterSave(id))
        XCTAssertTrue(sessions.asksBeforeClosingWindow(of: id), "its window would close, and the book be deleted, while it is saved")
        // Nothing takes the book away meanwhile, however its reader goes.
        sessions.readerClosed(ofBook: id)
        XCTAssertTrue(sessions.holds(id))
        let second = Task { await sessions.save(id, goesOn: false) }
        let closes = await eventually { !sessions.goesOnAfterSave(id) }
        XCTAssertTrue(closes, "the window that closes was forgotten")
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

        let cancelled = await sessions.save(id, goesOn: true)
        XCTAssertFalse(cancelled)
        XCTAssertEqual(talk.askedAbout, [theirs.title])
        XCTAssertEqual(talk.reasons, [], "a Cancel is no failure")
        XCTAssertNil(library.importDecisions.current, "the library's own question needs a Library window")
        XCTAssertTrue(sessions.holds(id))
        XCTAssertEqual(library.library.books.map(\.id), [theirs.id])
        XCTAssertEqual(notes(of: own.bookByID(id)), ["mine"])
        XCTAssertEqual(try inLibraryFolder(), folder)

        talk.keepsBoth = true
        let kept = await sessions.save(id, goesOn: true)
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

        let saved = await sessions.save(id, goesOn: false)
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
        var saved = await sessions.save(id, goesOn: true)
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.reasons, [away.reasonIndexWasNotSaved])

        let library = makeLibrary()
        connect(sessions, to: library)
        let obstruction = try WriteObstruction.place(at: TextMouthPaths.libraryIndexFile)
        defer { obstruction.clear() }
        saved = await sessions.save(id, goesOn: true)
        XCTAssertFalse(saved)
        XCTAssertEqual(talk.reasons.count, 2)
        XCTAssertFalse(talk.reasons.contains { $0.contains(".tmb") }, "\(talk.reasons)")
        XCTAssertEqual(library.library.books.map(\.id), [])
        XCTAssertEqual(try inLibraryFolder(), before)
        XCTAssertTrue(sessions.holds(id))

        obstruction.clear()
        saved = await sessions.save(id, goesOn: true)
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
            let saved = await sessions.save(id, goesOn: true)
            XCTAssertFalse(saved)
            XCTAssertTrue(wasMarked.value, "a crash during the save would have lost the book")
            XCTAssertEqual(isThere(mark), isChanged)
            XCTAssertEqual(sessions.isChanged(id), isChanged)
        }
        XCTAssertEqual(talk.reasons.count, 2)
        sessions.endAll()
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
    private func startAgain(with folder: URL) -> (LibraryViewModel, TemporaryBookSessions, SaveTalk) {
        // No write of the library before lands in this one's index.
        LibraryPersistenceService.flushPendingSave()
        let library = makeLibrary()
        library.readerOpener = { _ in }
        library.loadLibraryIndex()
        let (sessions, talk) = makeSessions(savingTo: library)
        library.bringBackTemporaryBooks(TemporaryBookSessions.changedBooksLeft().filter {
            $0.imported.book.home.directory?.lastPathComponent == folder.lastPathComponent
        }, sessions: sessions)
        return (library, sessions, talk)
    }

    /// TextMouth ends during a save, at each point of it, with a copy of the same file in the library and without one.
    /// The next start finds the book in one place, the library once it has the book's row and the temporary books
    /// before, with all that was done in it, the last bookmark included, which the copy lacks. From there it can be saved.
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
                try own.home.waitForSaves()

                let (library, next, talk) = startAgain(with: folder)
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
                    let saved = await next.save(id, goesOn: false)
                    XCTAssertTrue(saved, "\(story): \(talk.reasons)")
                }
                XCTAssertEqual(library.library.books.filter { $0.id == id }.count, 1, story)
                XCTAssertEqual(notes(of: library.bookByID(id)), ["before", "meanwhile"], story)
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

        let (library, next, _) = startAgain(with: folder)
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
                    let saved = await sessions.save(id, goesOn: true)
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
                    (library, sessions, talk) = startAgain(with: folder)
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
                let record = Book(
                    record: try BookInfo.load(from: row.tmbDirectory), filePath: row.filePath, folderPath: row.folderPath,
                    tmbDirectoryName: row.tmbDirectoryName, home: row.home
                )
                XCTAssertEqual(notes(of: record), expectedNotes, "round \(round): \(log)")
            }

            if sessions.holds(id) {
                let (open, last) = (sessions, talk)
                let saves = [true, false].map { goesOn in Task { await open.save(id, goesOn: goesOn) } }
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
