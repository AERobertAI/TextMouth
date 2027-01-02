import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// An open temporary book (FR131): the registry that knows its library, the reader on that library, and what the reader
/// leaves out of the listener's own records.
final class TemporaryBookSessionTests: TemporaryBookTestCase {
    /// The registry answers for a temporary book alone, with a library that holds just that book, and the book's window
    /// says what it is before anything else.
    @MainActor
    func testTheRegistryKnowsTheBooksOwnLibrary() throws {
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: note())
        let book = owner.imported.book
        var configured: LibraryViewModel?
        let id = try XCTUnwrap(sessions.begin(owner) { configured = $0 })
        XCTAssertEqual(id, book.id)
        let library = try XCTUnwrap(sessions.library(ofBook: id))
        XCTAssertTrue(configured === library)
        XCTAssertEqual(library.library.books.map(\.id), [id])
        XCTAssertEqual(library.home, book.home)
        XCTAssertTrue(sessions.holds(id))
        XCTAssertEqual(sessions.bookIDs, [id])
        XCTAssertNil(sessions.library(ofBook: UUID()))
        XCTAssertNil(sessions.begin(owner), "a second reader's library would write over the first one's changes")

        let prefix = TemporaryBookWording.windowTitlePrefix
        XCTAssertEqual(prefix, "Temporary Book")
        for fromList in [false, true] {
            XCTAssertTrue(BookReaderWindowView.windowTitle(for: book, readFromReadingList: fromList).hasPrefix("\(prefix): "))
        }
        let theirs = Book(title: book.title, format: .txt, filePath: "", md5Hash: "")
        XCTAssertFalse(BookReaderWindowView.windowTitle(for: theirs, readFromReadingList: false).hasPrefix(prefix))

        sessions.end(id)
        XCTAssertFalse(sessions.holds(id))
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(try directory(of: book)))
    }

    /// The book stays for as long as a reader has it open and goes when the last one has closed. A reader that closes
    /// any other book takes nothing away.
    @MainActor
    func testTheBookGoesWithItsLastReader() throws {
        let idle = traces()
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: note())
        let book = owner.imported.book
        let folder = try directory(of: book)
        let id = try XCTUnwrap(sessions.begin(owner))
        let library = try XCTUnwrap(sessions.library(ofBook: id))
        let first = openReader(on: book, in: library)
        let second = openReader(on: book, in: library)
        waitForReaderToLoad(first)
        waitForReaderToLoad(second)

        sessions.readerClosed(ofBook: UUID())
        sessions.readerClosed(ofBook: id)
        XCTAssertTrue(sessions.holds(id), "two readers have it open")
        first.close()
        sessions.readerClosed(ofBook: id)
        XCTAssertTrue(sessions.holds(id), "one reader has it open")
        TemporaryBook.waitForRemovals()
        XCTAssertTrue(isThere(folder))

        second.close()
        sessions.readerClosed(ofBook: id)
        XCTAssertFalse(sessions.holds(id))
        XCTAssertNil(sessions.library(ofBook: id))
        sessions.readerClosed(ofBook: id)
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
        XCTAssertEqual(traces(), idle)
    }

    /// Quitting takes every open book off the disk before it returns.
    @MainActor
    func testTheEndOfAllWaitsForEveryRemoval() throws {
        let idle = traces()
        let sessions = TemporaryBookSessions()
        let folders = try ["First.txt", "Second.txt"].map { name -> URL in
            let owner = try TemporaryBook.make(from: note(name))
            XCTAssertNotNil(sessions.begin(owner))
            return try directory(of: owner.imported.book)
        }
        XCTAssertEqual(sessions.bookIDs.count, 2)
        sessions.endAll()
        XCTAssertTrue(sessions.bookIDs.isEmpty)
        for folder in folders { XCTAssertFalse(isThere(folder)) }
        XCTAssertEqual(traces(), idle)
    }

    /// Listening to a temporary book and hearing it to its end leave nothing in the listener's statistics, tell nobody of
    /// a finished book, and don't make it the book to continue with. The same steps on a book of the library do all three,
    /// so the comparison fails if a guard goes.
    @MainActor
    func testTheReaderLeavesTheListenersRecordsAlone() throws {
        let stats = ReadingStatsService.shared
        let saved = stats.stats
        let config = ConfigService.shared
        let lastOpened = config.config.lastOpenedBookID
        addTeardownBlock { @MainActor in
            stats.endSession()
            stats.stats = saved
            stats.save()
            config.config.lastOpenedBookID = lastOpened
        }
        stats.endSession()
        // The books that were told as finished, which the center may tell on any thread.
        let finished = OSAllocatedUnfairLock(initialState: [UUID]())
        let token = NotificationCenter.default.addObserver(forName: .bookDidFinish, object: nil, queue: nil) { note in
            if let id = note.userInfo?[ReadingStatsService.finishedBookIDKey] as? UUID { finished.withLock { $0.append(id) } }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: note())
        let book = owner.imported.book
        let id = try XCTUnwrap(sessions.begin(owner))
        let reader = openReader(on: book, in: try XCTUnwrap(sessions.library(ofBook: id)))
        waitForReaderToLoad(reader)
        XCTAssertFalse(reader.countsListening)
        XCTAssertEqual(config.config.lastOpenedBookID, lastOpened)
        reader.startListeningSession()
        XCTAssertFalse(stats.hasActiveSession)
        reader.finishAtTheEnd(replayingAFinishedEnd: false)
        XCTAssertEqual(stats.stats.finishedBooks.map(\.bookID), saved.finishedBooks.map(\.bookID))
        XCTAssertEqual(finished.withLock { $0 }, [])
        reader.close()
        sessions.readerClosed(ofBook: id)

        // The listener's own book, for comparison.
        let theirs = try FileImportService.importFile(from: note("Theirs.txt"), toFolder: shelf)
        let model = LibraryViewModel(initializeServices: false)
        model.library.books.append(theirs)
        let usual = openReader(on: theirs, in: model)
        waitForReaderToLoad(usual)
        XCTAssertTrue(usual.countsListening)
        XCTAssertEqual(config.config.lastOpenedBookID, theirs.id.uuidString)
        usual.startListeningSession()
        XCTAssertTrue(stats.hasActiveSession)
        usual.endListeningSession()
        XCTAssertFalse(stats.hasActiveSession)
        usual.finishAtTheEnd(replayingAFinishedEnd: false)
        XCTAssertEqual(stats.stats.finishedBooks.last?.bookID, theirs.id.uuidString)
        XCTAssertEqual(finished.withLock { $0 }, [theirs.id])
    }

    /// The command's one call imports the item apart from the library and asks for a reader of the book, which the
    /// registry then knows. An item that is no book asks for none and leaves nothing.
    @MainActor
    func testOpeningAsksForAReaderOfTheRegisteredBook() async throws {
        let idle = traces()
        let sessions = TemporaryBookSessions()
        let model = LibraryViewModel(initializeServices: false)
        var asked: [UUID] = []
        model.readerOpener = { asked.append($0) }

        let id = try await model.openTemporaryBook(from: note(), sessions: sessions).get()
        XCTAssertEqual(asked, [id])
        XCTAssertTrue(sessions.holds(id))
        XCTAssertNil(model.bookByID(id))
        XCTAssertTrue(model.library.books.isEmpty)

        let blank = try write("  \n ", to: "Blank.txt")
        guard case .failure = await model.openTemporaryBook(from: blank, sessions: sessions) else {
            return XCTFail("a text without a word is no book")
        }
        XCTAssertEqual(asked, [id])
        XCTAssertEqual(sessions.bookIDs, [id])
        sessions.endAll()
        XCTAssertEqual(traces(), idle)
    }
}
