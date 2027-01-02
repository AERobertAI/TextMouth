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
        temporary.saver = { _, _ in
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
}
