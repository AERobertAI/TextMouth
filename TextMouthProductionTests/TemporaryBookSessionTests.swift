import os
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// What a test's stand-in for Save to Library was asked, in order.
@MainActor
private final class SaveRequests {
    var all: [String] = []
}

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

        XCTAssertFalse(sessions.hasEnded(id))
        sessions.end(id)
        XCTAssertFalse(sessions.holds(id))
        XCTAssertTrue(sessions.hasEnded(id))
        XCTAssertFalse(sessions.hasEnded(UUID()))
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

    /// A locked temporary book leaves the remembered passwords as they are: its own is never kept, though the panel's
    /// choice asks for it, and the password typed for the same file in the library still waits for that book. The same
    /// steps on the library's book keep the one and take the other, so the comparison fails if a guard goes.
    @MainActor
    func testALockedBookKeepsAndTakesNoPassword() throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let source = try makeLockedPDF()
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: source)
        let book = owner.imported.book
        let id = try XCTUnwrap(sessions.begin(owner))
        let theirs = try LibraryViewModel.importSource(
            source, asksIfIndexFile: true, toFolder: shelf, observer: nil, chapterNames: nil
        ).book
        XCTAssertEqual(theirs.md5Hash, book.md5Hash, "the two are the same file")
        let model = LibraryViewModel(initializeServices: false)
        model.library.books.append(theirs)
        /// What the panel's Unlock hands over once the password fitted, with Remember on.
        func unlocked(_ reader: ReaderViewModel) throws {
            let choice = UnlockChoice(password: Secret("secret"), remember: true, removePassword: false)
            try UnlockedSources.unlock(fileAt: reader.book.bookFileURL, format: reader.book.format, password: choice.password)
            ReaderViewModel.unlockEnded(.success(()), choice: choice, book: reader.book, for: reader)
            CredentialStores.waitForWrites()
            waitForMainQueueTurn()
        }

        // The temporary book: a wrong password waits for the library's book of the same file.
        CredentialStores.keepUntilOpened(Secret("not this one"), forBook: book.md5Hash)
        XCTAssertFalse(ReaderViewModel.openWithRememberedPassword(book))
        try unlocked(openReader(on: book, in: try XCTUnwrap(sessions.library(ofBook: id))))
        XCTAssertEqual(store.rememberedPasswords(), [])
        XCTAssertNotNil(CredentialStores.takeTyped(forBook: book.md5Hash), "the typed password was taken from the library's book")

        // The library's book, for comparison.
        CredentialStores.keepUntilOpened(Secret("not this one"), forBook: theirs.md5Hash)
        XCTAssertFalse(ReaderViewModel.openWithRememberedPassword(theirs))
        XCTAssertNil(CredentialStores.takeTyped(forBook: theirs.md5Hash))
        try unlocked(openReader(on: theirs, in: model))
        XCTAssertEqual(store.rememberedPasswords(), [Secret("secret")])

        // The temporary book goes, by its library's own removal and then off the disk. The password that the library's
        // book of the same file has remembered stays: a library of one temporary book can't know of that book.
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        own.removeDeletedBook(book)
        sessions.endAll()
        CredentialStores.waitForWrites()
        XCTAssertEqual(store.password(forBook: theirs.md5Hash), Secret("secret"))
        // The library forgets it when its own last book of that file goes, so the guard is what kept it above.
        model.removeDeletedBook(theirs)
        CredentialStores.waitForWrites()
        XCTAssertNil(store.password(forBook: theirs.md5Hash))
    }

    /// What still saves through the library's own writer is offered for no temporary book: Edit Text, the audio editor,
    /// the transcript commands and Describe Pictures. The same files in the library are offered theirs.
    func testNoMenuOffersWhatCannotBeSavedYet() throws {
        let folder = try tracks()
        let text = try TemporaryBook.make(from: note())
        let sound = try TemporaryBook.make(from: folder)
        defer {
            text.end()
            sound.end()
        }
        XCTAssertEqual(PhoneBookActionCommand.commands(for: text.imported.book), [.goToSpokenPassage])
        XCTAssertEqual(PhoneBookActionCommand.commands(for: sound.imported.book), [])
        XCTAssertFalse(LibraryAudioCommand.isTranscribable(sound.imported.book))
        XCTAssertFalse(LibraryAudioCommand.isAudioEditable(sound.imported.book))
        XCTAssertFalse(LibraryViewModel.canDescribePictures(of: text.imported.book))
        XCTAssertFalse(BookTextEditSessions.canEditText(of: text.imported.book, isTranscribed: false))
        let listed = try FileImportService.importFile(from: note("Theirs.txt"), toFolder: shelf)
        XCTAssertTrue(BookTextEditSessions.canEditText(of: listed, isTranscribed: false))

        let theirs = try LibraryViewModel.importSource(
            folder.appendingPathComponent("01 First Evening.wav"), asksIfIndexFile: true, toFolder: shelf, observer: nil,
            chapterNames: nil
        ).book
        XCTAssertTrue(LibraryAudioCommand.isAudioEditable(theirs))
        XCTAssertTrue(PhoneBookActionCommand.commands(for: theirs).contains(.editAudio))
    }

    /// Save to Library is offered once something can save, and whoever asks says whether the book stays open. Until
    /// then a save does nothing, and so does one of a book that isn't open here. No password of one's own is offered for a
    /// temporary book.
    @MainActor
    func testSaveToLibraryIsOfferedOnceSomethingSaves() async throws {
        let sessions = TemporaryBookSessions()
        let owner = try TemporaryBook.make(from: note())
        let id = try XCTUnwrap(sessions.begin(owner))
        XCTAssertFalse(sessions.offersSave)
        let unsaved = await sessions.save(id, goesOn: true)
        XCTAssertFalse(unsaved)

        let asked = SaveRequests()
        sessions.saver = { [unowned sessions] id in
            let goesOn = sessions.goesOnAfterSave(id)
            asked.all.append("\(id) \(goesOn)")
            return goesOn
        }
        XCTAssertTrue(sessions.offersSave)
        let stays = await sessions.save(id, goesOn: true)
        let closes = await sessions.save(id, goesOn: false)
        let elsewhere = await sessions.save(UUID(), goesOn: true)
        XCTAssertEqual([stays, closes, elsewhere], [true, false, false])
        XCTAssertEqual(asked.all, ["\(id) true", "\(id) false"])

        XCTAssertNil(BookPasswordRequest(owner.imported.book))
        XCTAssertNotNil(BookPasswordRequest(Book(title: "Theirs", format: .txt, filePath: "", md5Hash: "")))
        sessions.endAll()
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
