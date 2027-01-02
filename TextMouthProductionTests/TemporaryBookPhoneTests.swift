import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// How often a test's stand-in for Save to Library was asked.
@MainActor
private final class SaveCount {
    var value = 0
}

/// A temporary book in the iPhone's one session (FR131): it opens from its own library, is never the book to open again,
/// goes on after Back while it plays, and is gone once it is left paused.
final class TemporaryBookPhoneTests: TemporaryBookTestCase {
    private var subscriptions = Set<AnyCancellable>()

    /// A session over `world` and `temporary`, whose readers the world makes on the library that holds each book, with a
    /// media session of the test's own. Its readers close when the test ends.
    @MainActor
    private func makeSession(in world: IntegrationWorld, temporary: TemporaryBookSessions) -> (PhoneSession, UserDefaults) {
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let preferences = makeSandboxedPreferences("TemporarySession")
        let timer = SleepTimerService()
        let session = PhoneSession(
            library: world.library,
            settings: world.settings,
            soundEffects: SoundEffectService(
                preferences: makeSandboxedPreferences("TemporarySounds"), player: HeldSoundEffectPlayer(holding: false)
            ),
            notificationCenter: world.notifications,
            autoplayRequests: world.autoplayRequests,
            preferences: preferences,
            temporaryBooks: temporary,
            makeReader: { book in
                world.openReader(for: book, in: temporary.library(ofBook: book.id), nowPlaying: media, sleepTimer: timer)
            }
        )
        addTeardownBlock { @MainActor in session.closeReader() }
        return (session, preferences)
    }

    /// The library's own way of opening a reader reaches a temporary book, whose reader works on the book's library. The
    /// session keeps no word of it for the next launch, and Back from the paused book closes it and takes it off the disk.
    @MainActor
    func testAPausedBookOpensAndIsGoneAfterBack() throws {
        let world = try makeIntegrationWorld("TemporaryPhonePaused")
        let temporary = TemporaryBookSessions()
        let (session, preferences) = makeSession(in: world, temporary: temporary)
        // Taken once the world has its own folder in the library.
        let idle = traces()
        var shown: [UUID] = []
        session.showReaderRequests.sink { shown.append($0) }.store(in: &subscriptions)

        let owner = try TemporaryBook.make(from: note())
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(temporary.begin(owner))
        world.library.readerOpener(id)

        let reader = try XCTUnwrap(session.reader)
        XCTAssertEqual(reader.book.id, id)
        XCTAssertTrue(reader.libraryViewModel === temporary.library(ofBook: id))
        XCTAssertEqual(shown, [id])
        XCTAssertEqual(session.bookInReach?.id, id)
        XCTAssertNil(world.library.bookByID(id))
        waitForReaderToLoad(reader)
        session.noteBookEngaged()
        session.noteAppLeavingForeground(readerScreenShowing: true)
        XCTAssertNil(preferences.string(forKey: PhoneSession.reopenBookKey), "the next launch would look for a book that is gone")

        session.leaveReader()
        XCTAssertTrue(reader.hasClosed)
        XCTAssertNil(session.reader)
        XCTAssertFalse(temporary.holds(id))
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
        XCTAssertEqual(traces(), idle)
        // Asked for again, the book is refused as any book that has gone.
        world.library.readerOpener(id)
        XCTAssertNil(session.reader)
    }

    /// A temporary book that plays goes on after Back, and Back from it once it is paused closes it. A book of the
    /// library that has played stays open after the same steps.
    @MainActor
    func testAPlayingBookGoesOnAfterBackUntilItIsPaused() throws {
        let world = try makeIntegrationWorld("TemporaryPhonePlaying")
        let temporary = TemporaryBookSessions()
        let (session, _) = makeSession(in: world, temporary: temporary)
        // Long enough that it is still playing when it is paused.
        let owner = try TemporaryBook.make(from: track("Long Evening.wav", seconds: 30))
        let id = try XCTUnwrap(temporary.begin(owner))
        world.library.readerOpener(id)
        let reader = try XCTUnwrap(session.reader)
        waitForReaderToLoad(reader)

        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "the book never played")
        session.leaveReader()
        XCTAssertFalse(reader.hasClosed, "Back closed a book that plays")
        XCTAssertTrue(temporary.holds(id))

        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == false && !reader.isHeard }, "the book never paused")
        session.leaveReader()
        XCTAssertTrue(reader.hasClosed)
        XCTAssertFalse(temporary.holds(id))

        // The listener's own book, for comparison: played and paused, it stays open behind the screen.
        let theirs = try world.makeSilentAudioBook(title: "Ferry Timetable", trackDurations: [30])
        let usual = try XCTUnwrap(session.open(theirs))
        waitForReaderToLoad(usual)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true })
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == false && !usual.isHeard })
        session.leaveReader()
        XCTAssertFalse(usual.hasClosed)
    }

    /// A changed book that is left paused closes its reader and stays on the disk until the listener has answered:
    /// Cancel goes back into the book, a save that fails brings the question again, and Delete takes the book away.
    @MainActor
    func testAChangedBookWaitsForItsAnswerAfterBack() async throws {
        let world = try makeIntegrationWorld("TemporaryPhoneQuestion")
        let temporary = TemporaryBookSessions()
        let (session, _) = makeSession(in: world, temporary: temporary)
        var shown: [UUID] = []
        session.showReaderRequests.sink { shown.append($0) }.store(in: &subscriptions)
        let owner = try TemporaryBook.make(from: note())
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(temporary.begin(owner))
        let own = try XCTUnwrap(temporary.library(ofBook: id))
        world.library.readerOpener(id)
        let first = try XCTUnwrap(session.reader)
        await waitForReaderToLoadYielding(first)
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 3, label: "the tide"))
        XCTAssertTrue(session.temporaryBookIsChanged(id))
        XCTAssertFalse(session.savesTemporaryBooks)

        session.leaveReader()
        XCTAssertTrue(first.hasClosed)
        XCTAssertNil(session.reader)
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [id])
        XCTAssertTrue(temporary.holds(id))
        TemporaryBook.waitForRemovals()
        XCTAssertTrue(isThere(folder), "the book went before its answer")

        // Cancel: back into the book, which has its bookmark.
        session.answerTemporaryBookQuestion(about: id, .cancel)
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [])
        let second = try XCTUnwrap(session.reader)
        XCTAssertFalse(second === first)
        XCTAssertEqual(second.book.bookmarks.map(\.label), ["the tide"])
        XCTAssertEqual(shown, [id, id])
        await waitForReaderToLoadYielding(second)

        // Save to Library that fails: the question comes again, and the book is still there.
        let saves = SaveCount()
        temporary.saver = { _ in
            saves.value += 1
            return false
        }
        XCTAssertTrue(session.savesTemporaryBooks)
        session.leaveReader()
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [id])
        session.answerTemporaryBookQuestion(about: id, .save)
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [])
        let askedAgain = await eventually { session.temporaryBookQuestions.map(\.id) == [id] }
        XCTAssertTrue(askedAgain)
        XCTAssertEqual(saves.value, 1)
        XCTAssertTrue(isThere(folder))

        // Delete: the book goes. An answer about a book that isn't asked about does nothing.
        session.answerTemporaryBookQuestion(about: UUID(), .delete)
        session.answerTemporaryBookQuestion(about: id, .delete)
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [])
        XCTAssertFalse(temporary.holds(id))
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
    }

    // MARK: - Save to Library

    /// Has the books of `temporary` saved to the library of `world`, whose alerts show at once. What a save brought there
    /// goes when the test ends.
    @MainActor
    private func connect(_ temporary: TemporaryBookSessions, to world: IntegrationWorld) {
        let library = world.library
        library.listenerPlace = { .library }
        library.isScreenCovered = { false }
        temporary.saver = { [unowned temporary] id in await library.saveTemporaryBook(id, sessions: temporary) }
        addTeardownBlock { @MainActor in
            library.importOperationQueue.stepObserver = nil
            for book in library.library.books where book.folderPath.isEmpty { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
    }

    /// Save to Library for the book on screen: its reader stays, and works on the library's book. To keep a book is to
    /// have opened it, so it counts as opened though it never played, and the next launch can open it again. Closed, it
    /// stays in the library without a question, and its private copy goes.
    @MainActor
    func testASavedBookStaysOpenInItsReader() async throws {
        let world = try makeIntegrationWorld("TemporaryPhoneSaved")
        let temporary = TemporaryBookSessions()
        let (session, preferences) = makeSession(in: world, temporary: temporary)
        connect(temporary, to: world)
        let owner = try TemporaryBook.make(from: note())
        let folder = try directory(of: owner.imported.book)
        let id = try XCTUnwrap(temporary.begin(owner))
        world.library.readerOpener(id)
        let reader = try XCTUnwrap(session.reader)
        await waitForReaderToLoadYielding(reader)
        XCTAssertNil(preferences.string(forKey: PhoneSession.reopenBookKey))

        let isSaved = await temporary.save(id)
        XCTAssertTrue(isSaved)
        XCTAssertTrue(session.reader === reader)
        XCTAssertFalse(reader.hasClosed)
        XCTAssertTrue(reader.libraryViewModel === world.library)
        XCTAssertEqual(session.bookInReach?.id, id)
        XCTAssertNotNil(world.library.bookByID(id)?.lastOpened)
        session.noteAppLeavingForeground(readerScreenShowing: true)
        XCTAssertEqual(preferences.string(forKey: PhoneSession.reopenBookKey), id.uuidString)

        session.closeReader()
        XCTAssertTrue(reader.hasClosed)
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [])
        XCTAssertNotNil(world.library.bookByID(id)?.lastOpened, "the book was left as one that nobody opened")
        TemporaryBook.waitForRemovals()
        XCTAssertFalse(isThere(folder))
    }

    /// Save to Library in the question after Back, with a copy of the same file in the library: whether to keep both is
    /// asked over whichever screen shows. Cancel there, and a save that fails, which says why, bring the question about the
    /// book again. Once the library has the book, nothing is asked and no reader opens.
    @MainActor
    func testASaveAfterBackAsksAboutTheLibrarysCopyAndSaysWhyItFailed() async throws {
        let world = try makeIntegrationWorld("TemporaryPhoneSave")
        let temporary = TemporaryBookSessions()
        let (session, _) = makeSession(in: world, temporary: temporary)
        connect(temporary, to: world)
        let source = try note()
        let theirs = try FileImportService.importFile(from: source, toFolder: shelf)
        world.library.library.books.append(theirs)
        let id = try XCTUnwrap(temporary.begin(try TemporaryBook.make(from: source)))
        let own = try XCTUnwrap(temporary.library(ofBook: id))
        world.library.readerOpener(id)
        await waitForReaderToLoadYielding(try XCTUnwrap(session.reader))
        XCTAssertTrue(own.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 3, label: "the tide"))
        session.leaveReader()
        /// Chooses Save to Library, and answers whether to keep both.
        func save(keepingBoth keepsBoth: Bool) async {
            XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [id])
            session.answerTemporaryBookQuestion(about: id, .save)
            let asked = await eventually { !session.keepBothQuestions.isEmpty }
            XCTAssertTrue(asked, "nothing was said of the library's copy")
            XCTAssertEqual(session.keepBothQuestions.first?.book.id, id)
            XCTAssertEqual(session.keepBothQuestions.first?.existing.id, theirs.id)
            XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [], "two questions about one book")
            session.answerKeepBothQuestion(keepsBoth: keepsBoth)
            XCTAssertTrue(session.keepBothQuestions.isEmpty)
        }

        await save(keepingBoth: false)
        var isAskedAgain = await eventually { session.temporaryBookQuestions.map(\.id) == [id] }
        XCTAssertTrue(isAskedAgain)
        XCTAssertFalse(world.library.showError, "a Cancel is no failure")

        world.library.importOperationQueue.stepObserver = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        await save(keepingBoth: true)
        isAskedAgain = await eventually { session.temporaryBookQuestions.map(\.id) == [id] }
        XCTAssertTrue(isAskedAgain)
        XCTAssertTrue(world.library.showError)
        XCTAssertEqual(world.library.errorTitle, TemporaryBookWording.notSaved(title: "Harbour Notes"))
        XCTAssertTrue(world.library.errorMessage?.contains(ImportFailure.outOfSpaceDescription) == true, "\(world.library.errorMessage ?? "nothing")")
        XCTAssertTrue(temporary.holds(id))
        world.library.showError = false

        world.library.importOperationQueue.stepObserver = nil
        await save(keepingBoth: true)
        let isSaved = await eventually(timeout: 30) { world.library.bookByID(id) != nil && !temporary.holds(id) }
        XCTAssertTrue(isSaved)
        XCTAssertEqual(world.library.bookByID(id)?.bookmarks.map(\.label), ["the tide"])
        XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [])
        XCTAssertNil(session.reader, "a book that was closed came back")
        // An answer to nothing does nothing.
        session.answerKeepBothQuestion(keepsBoth: true)
    }

    /// Back from a book that is being saved asks nothing, and the book stays closed once the library has it. If the save
    /// fails, the question about the book comes after all.
    @MainActor
    func testABookThatIsClosedWhileItIsSavedStaysClosed() async throws {
        for works in [true, false] {
            let world = try makeIntegrationWorld("TemporaryPhoneClosed\(works)")
            let temporary = TemporaryBookSessions()
            let (session, _) = makeSession(in: world, temporary: temporary)
            connect(temporary, to: world)
            let id = try XCTUnwrap(temporary.begin(try TemporaryBook.make(from: note("\(works).txt"))))
            world.library.readerOpener(id)
            await waitForReaderToLoadYielding(try XCTUnwrap(session.reader))
            let gate = DispatchSemaphore(value: 0)
            world.library.importOperationQueue.stepObserver = { step, _ in
                guard step == .copying else { return }
                _ = gate.wait(timeout: .now() + 30)
                if !works { throw CocoaError(.fileWriteOutOfSpace) }
            }

            let saving = Task { await temporary.save(id) }
            let underWay = await eventually { temporary.isSaving(id) }
            XCTAssertTrue(underWay)
            session.leaveReader()
            XCTAssertNil(session.reader)
            XCTAssertTrue(temporary.holds(id))
            XCTAssertEqual(session.temporaryBookQuestions.map(\.id), [], "a book that is being saved has its answer")
            gate.signal()
            let isSaved = await saving.value
            XCTAssertEqual(isSaved, works)
            let isAsked = await eventually(timeout: works ? 0.5 : 5) { !session.temporaryBookQuestions.isEmpty }
            XCTAssertEqual(isAsked, !works)
            XCTAssertNil(session.reader)
            XCTAssertEqual(world.library.bookByID(id) != nil, works)
            temporary.endAll()
        }
    }
}
