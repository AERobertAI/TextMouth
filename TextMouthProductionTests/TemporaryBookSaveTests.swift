import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Save to Library (FR131): a temporary book becomes a book of the library with everything that was done in it, and a
/// save that fails anywhere leaves both the library and the temporary book as they were.
final class TemporaryBookSaveTests: TemporaryBookTestCase {
    private var subscriptions = Set<AnyCancellable>()

    /// The notes of the bookmarks of `book`, in the order of their numbers.
    private func notes(of book: Book?) -> [String] {
        (book?.bookmarks ?? []).sorted { $0.number < $1.number }.map(\.label)
    }

    /// The listener's library, as a model that starts nothing by itself, whose saved books leave the disk with the test.
    @MainActor
    private func makeLibrary() -> LibraryViewModel {
        let library = LibraryViewModel(initializeServices: false)
        addTeardownBlock { @MainActor in
            library.importOperationQueue.stepObserver = nil
            for book in library.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        return library
    }

    /// The book comes into the library with its ID, its place and its bookmark, in the index on the disk, and its
    /// reader is told to turn to it. The file it was opened from stays as it is, and the private copy goes once its
    /// last reader has closed.
    @MainActor
    func testTheBookBecomesTheLibrarysWithWhatWasDoneInIt() async throws {
        let source = try note()
        let before = try ItemOnDisk.all(in: sources)
        let library = makeLibrary()
        let sessions = TemporaryBookSessions()
        var told: [[UUID]] = []
        sessions.saves.sink { told.append([$0.temporary, $0.saved]) }.store(in: &subscriptions)

        let owner = try TemporaryBook.make(from: source)
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let reader = openReader(on: owner.imported.book, in: own)
        await waitForReaderToLoadYielding(reader)
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 4, label: "the second ferry"))
        own.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: 9))
        XCTAssertTrue(sessions.isChanged(id))

        let saved = await library.saveTemporaryBook(id, sessions: sessions)
        XCTAssertTrue(saved)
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

        XCTAssertEqual(told, [[id, id]])
        XCTAssertFalse(sessions.holds(id))
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        XCTAssertTrue(isThere(folder), "a reader still has the private copy open")
        XCTAssertFalse(isThere(folder.appendingPathComponent(TemporaryBookSessions.changedMarkName)))
        reader.close()
        sessions.readerClosed(ofBook: id)
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
        XCTAssertEqual(try ItemOnDisk.all(in: sources), before)
        // A second save of the same book finds no temporary book.
        let again = await library.saveTemporaryBook(id, sessions: sessions)
        XCTAssertFalse(again)
        XCTAssertEqual(library.library.books.map(\.id), [id])
    }

    /// A book that plays in a window goes on playing after a save: its window's reader is told to give way, and the
    /// request to play waits for the reader that takes over. A save that closes the book leaves no such request behind,
    /// which would start the book the next time anybody opened it.
    @MainActor
    func testAPlayingBookGoesOnInItsWindowUnlessTheSaveClosesIt() async throws {
        let world = try makeIntegrationWorld("TemporarySavePlaying")
        let sessions = TemporaryBookSessions()
        addTeardownBlock { @MainActor in
            for book in world.library.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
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

            let saved = await world.library.saveTemporaryBook(id, sessions: sessions, goesOn: goesOn)
            XCTAssertTrue(saved)
            XCTAssertNotNil(world.library.bookByID(id))
            XCTAssertTrue(reader.hasSwitchedWindow, "goes on: \(goesOn)")
            XCTAssertEqual(shown, [], "goes on: \(goesOn)")
            XCTAssertEqual(world.autoplayRequests.hasRequest(for: id), goesOn)
            world.autoplayRequests.discard(for: id)
            reader.close()
            sessions.readerClosed(ofBook: id)
        }
    }

    /// The library holds the same file already, so Save to Library asks the library's own question. Cancel leaves the
    /// book temporary with what was done in it, and the library with its one book and nothing more in its folder. Keep
    /// Both saves the book beside the library's, with its bookmark.
    @MainActor
    func testTheLibrarysOwnBookOfTheSameFileIsAskedAbout() async throws {
        keepDeletionsOutOfTheTrash()
        let source = try note()
        let library = makeLibrary()
        let theirs = try FileImportService.importFile(from: source, toFolder: shelf)
        library.library.books.append(theirs)
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: source)
        let id = try XCTUnwrap(sessions.begin(owner))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 2, label: "mine"))
        let inLibrary = Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path))
        /// Starts a save, answers the question that it leads to, and says how the save ended.
        func save(answering answer: ImportDecisionAnswer) async -> Bool {
            let saving = Task { @MainActor in await library.saveTemporaryBook(id, sessions: sessions) }
            let asked = await eventually(timeout: 30) { library.importDecisions.current != nil }
            XCTAssertTrue(asked, "the library asked nothing about its own book of the same file")
            if asked { library.answerCurrentImportDecision(answer) }
            return await saving.value
        }

        let cancelled = await save(answering: .cancel)
        XCTAssertFalse(cancelled)
        XCTAssertTrue(sessions.holds(id))
        XCTAssertEqual(library.library.books.map(\.id), [theirs.id])
        XCTAssertEqual(notes(of: own.bookByID(id)), ["mine"])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path)), inLibrary)

        let kept = await save(answering: .keepBoth)
        XCTAssertTrue(kept)
        XCTAssertFalse(sessions.holds(id))
        XCTAssertEqual(library.library.books.count, 2)
        let saved = try XCTUnwrap(library.library.books.first { $0.id != theirs.id })
        XCTAssertTrue(saved.belongsToSharedLibrary)
        XCTAssertEqual(notes(of: saved), ["mine"])
        XCTAssertEqual(notes(of: library.bookByID(theirs.id)), [])
    }

    /// Bookmarks, moves of the place and saves that fail at a random step, in random order, and at the end a save that
    /// works. After each failure the library holds nothing of the book, in its model, its index or its folder, and the
    /// temporary book is open with all that a small model of it expects. At the end the library's book has exactly that.
    @MainActor
    func testSavesThatFailLeaveBothSidesAsTheyWere() async throws {
        var random = SystemRandomNumberGenerator()
        for round in 0..<6 {
            let library = makeLibrary()
            let sessions = TemporaryBookSessions()
            let owner = try TemporaryBook.make(from: note("Round \(round).txt"))
            let id = try XCTUnwrap(sessions.begin(owner))
            let own = try XCTUnwrap(sessions.library(ofBook: id))
            let package = try XCTUnwrap(own.home.package)
            let inLibrary = Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path))
            // The model: the notes in order, and the place.
            var expectedNotes: [String] = []
            var expectedPlace: Int?
            var log: [String] = []

            for step in 0..<Int.random(in: 3...7, using: &random) {
                switch Int.random(in: 0..<3, using: &random) {
                case 0:
                    let note = "note \(step)"
                    XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: step, label: note))
                    expectedNotes.append(note)
                    log.append("bookmark")
                case 1:
                    expectedPlace = Int.random(in: 1...40, using: &random)
                    own.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: expectedPlace ?? 0))
                    log.append("place")
                default:
                    let steps = [ImportStep.copying, .checkingPackage, .savingRecord, .publishing]
                    let failing = try XCTUnwrap(steps.randomElement(using: &random))
                    log.append("failed save at \(failing)")
                    library.importOperationQueue.stepObserver = { reached, _ in
                        if reached == failing { throw CocoaError(.fileWriteOutOfSpace) }
                    }
                    let saved = await library.saveTemporaryBook(id, sessions: sessions)
                    library.importOperationQueue.stepObserver = nil
                    XCTAssertFalse(saved, "round \(round): \(log)")
                    XCTAssertNil(library.bookByID(id), "round \(round): \(log)")
                    XCTAssertEqual(
                        Set(try FileManager.default.contentsOfDirectory(atPath: TextMouthPaths.libraryDir.path)), inLibrary,
                        "round \(round): \(log)"
                    )
                    XCTAssertTrue(sessions.holds(id), "round \(round): \(log)")
                }
                // The temporary book is as the model has it, in its row and in its own record.
                try own.home.waitForSaves()
                let row = try XCTUnwrap(own.bookByID(id))
                let recorded = Book(
                    record: try BookInfo.load(from: package), filePath: row.filePath, folderPath: row.folderPath,
                    tmbDirectoryName: row.tmbDirectoryName, home: own.home
                )
                for book in [row, recorded] {
                    XCTAssertEqual(notes(of: book), expectedNotes, "round \(round): \(log)")
                    XCTAssertEqual(book.readingPosition?.characterOffset, expectedPlace, "round \(round): \(log)")
                }
            }

            let saved = await library.saveTemporaryBook(id, sessions: sessions)
            XCTAssertTrue(saved, "round \(round): \(log)")
            let row = try XCTUnwrap(library.bookByID(id))
            XCTAssertEqual(notes(of: row), expectedNotes, "round \(round): \(log)")
            XCTAssertEqual(row.readingPosition?.characterOffset, expectedPlace, "round \(round): \(log)")
            XCTAssertEqual(library.library.books.count, 1)
            TemporaryBook.waitForRemovals()
            XCTAssertFalse(isThere(package.deletingLastPathComponent()), "no reader had the private copy open")
            try? FileManager.default.removeItem(at: row.tmbDirectory)
        }
    }
}
