import Combine
import XCTest
@testable import TextMouth

/// The Mac test host exercises the iPhone's `PhoneSession` with up to two
/// real readers of silent audiobooks. Each test has its own library, settings,
/// notification center, requests and media session. The player records the
/// requested sounds and the media session installs no system controls.
@MainActor
final class PhoneSessionTests: XCTestCase {
    /// Subscriptions a test keeps until it ends.
    private var subscriptions = Set<AnyCancellable>()
    /// The queue the next reader loads its book on: nil, the app's own, until
    /// a test holds the load (`holdLoads()`).
    private var loadQueue: DispatchQueue?

    // MARK: - Opening

    /// A book opens at once, with its reader held here and its sounds set
    /// before anything can play. The reader is loading, and nothing plays.
    func testOpeningMakesAReaderAndWaitsAtItsPlace() throws {
        let world = try makeIntegrationWorld("PhoneOpen")
        let book = try world.makeSilentAudioBook(
            title: "Tide Tables",
            trackDurations: [5, 5],
            savedPosition: ReadingPosition(chapterIndex: 1, characterOffset: 10, globalCharacterOffset: 60)
        )
        let sounds = makeSounds()
        let session = makeSession(in: world, sounds: sounds)

        let reader = try XCTUnwrap(session.open(book))

        XCTAssertTrue(session.reader === reader)
        XCTAssertTrue(reader.soundEffectService === sounds, "A Play from the AirPods could come before any view")
        XCTAssertEqual(session.snapshot?.bookID, book.id)
        XCTAssertEqual(session.snapshot?.title, "Tide Tables")
        XCTAssertEqual(session.snapshot?.isLoading, true)
        XCTAssertNil(session.listeningReader)
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { session.snapshot?.isLoading == false }, "The snapshot never saw the load end")
        XCTAssertEqual(reader.currentChapterIndex, 1, "Not at its saved place")
        XCTAssertEqual(reader.currentCharacterOffset, 10, "Not at its saved place")
        XCTAssertFalse(reader.isPlaybackUnderWay, "A book waits at its place until Play")
    }

    /// Opening the book already on screen keeps its reader.
    func testOpeningTheOpenBookKeepsItsReader() throws {
        let world = try makeIntegrationWorld("PhoneOpenAgain")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let first = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(first)

        XCTAssertTrue(session.open(book) === first)
        XCTAssertFalse(first.hasClosed)
    }

    /// The reader starts from the library's own row, not from a row a view read
    /// a while ago, which could hold an older place.
    func testAStaleRowOpensAtTheLibrarysPlace() throws {
        let world = try makeIntegrationWorld("PhoneStaleRow")
        let stale = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let index = try XCTUnwrap(world.library.library.books.firstIndex { $0.id == stale.id })
        world.library.library.books[index].readingPosition = ReadingPosition(
            chapterIndex: 1, characterOffset: 20, globalCharacterOffset: 70
        )
        let session = makeSession(in: world)

        let reader = try XCTUnwrap(session.open(stale))
        waitForReaderToLoad(reader)

        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 20)
    }

    /// A book no longer in the library is refused, never stood in for with a
    /// placeholder, as the Mac's window does for a missing book.
    func testABookNoLongerInTheLibraryIsRefused() throws {
        let world = try makeIntegrationWorld("PhoneOpenMissing")
        let session = makeSession(in: world)
        let missing = Book(title: "Missing Volume", format: .txt, filePath: "/nonexistent/missing.txt", md5Hash: "m")

        XCTAssertNil(session.open(missing))
        XCTAssertNil(session.reader)
        XCTAssertNil(session.snapshot)
    }

    // MARK: - Opening an editor during a call (B493)

    /// Simulate a call pausing a text book, then open its text or another
    /// book's audio in the real editor hubs. Neither opening nor closing
    /// the editor should let the call's end start the book.
    func testOpeningEitherEditorCancelsResumeAfterACall() async throws {
        let world = try makeIntegrationWorld("PhoneEditorCall")
        let book = try importMarkdown("Meeting at nine.", named: "Minutes.md", into: world)
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        let loaded = await eventually { !reader.isLoading }
        XCTAssertTrue(loaded)

        var policy = PhoneAudioEventPolicy()
        let text = PhoneFileEditorHub()
        let audio = PhoneAudioEditorHub()
        session.interruption.cancelResume = { policy.listenerPaused() }
        session.installEditorPauses(text: text, audio: audio)

        /// Playback itself stays silent. The policy remembers the same
        /// reader the session sees already paused when each editor opens.
        func beginCall() {
            let began = PhoneAudioEvent.interruptionBegan(becauseRouteDisconnected: false)
            XCTAssertEqual(policy.respond(to: began, bookCountsAsPlaying: true, readerID: reader.readerID), .pauseAndSave)
            XCTAssertEqual(policy.interruptedReaderID, reader.readerID)
            XCTAssertNil(session.pauseBookForPreview(), "There is no active playback to pause")
        }

        /// Only a call without an editor may resume this reader.
        func endCall() -> PhoneAudioResponse {
            policy.respond(to: .interruptionEnded(shouldResume: true), bookCountsAsPlaying: false, readerID: reader.readerID)
        }

        beginCall()
        XCTAssertEqual(endCall(), .resumeReader(readerID: reader.readerID))

        beginCall()
        let document = PhoneFileEditorDocument(
            kind: .bookText(book.id), title: book.title, text: "Meeting at nine.",
            save: { _ in .saved(announcement: nil) }, close: {}
        )
        let opened = await text.open(from: .reader) { .success(document) }
        XCTAssertTrue(opened)
        let editor = try XCTUnwrap(text.screen)
        XCTAssertEqual(endCall(), .nothing, "The call ended while Edit Text was open")
        await editor.cancel(text: document.text)
        text.screenDismissed()
        XCTAssertNil(text.screen)
        XCTAssertFalse(reader.isPlaybackUnderWay)

        let fixture = try AudioEditorTestBook.ramp(seconds: 1, for: self)
        let harness = try await EditorHarness.open(fixture, for: self)
        beginCall()
        audio.present(harness.model)
        XCTAssertNil(policy.interruptedReaderID, "Edit Audio must cancel resume as it opens")
        let ready = await eventually { harness.model.hasPreview }
        XCTAssertTrue(ready)
        audio.close()
        audio.screenDismissed()
        XCTAssertNil(audio.screen)
        XCTAssertEqual(endCall(), .nothing, "The call ended after Edit Audio closed")
        XCTAssertFalse(reader.isPlaybackUnderWay)
    }

    // MARK: - Two Readers at Most

    /// Opening another book leaves the first going on behind it, still playing,
    /// and in the Continue row.
    func testOpeningAnotherBookLeavesTheFirstPlaying() throws {
        let pair = try makePlayingPair("PhonePairOpen")

        XCTAssertTrue(pair.session.reader === pair.second)
        XCTAssertTrue(pair.session.listeningReader === pair.first)
        XCTAssertFalse(pair.first.hasClosed)
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "Opening a book stopped the one playing")
        XCTAssertEqual(pair.session.continueSnapshot?.bookID, pair.firstBook.id)
        XCTAssertEqual(pair.session.listeningSnapshot?.isPlaying, true)
    }

    /// Play in the second book pauses the first, closes it, and leaves the
    /// second the one reader.
    func testPlayingTheSecondPausesAndClosesTheFirst() throws {
        let pair = try makePlayingPair("PhonePairPlay")

        pair.session.togglePlayPause()

        XCTAssertTrue(eventually(within: 30) { pair.session.snapshot?.isPlaying == true }, "The second never played")
        XCTAssertTrue(eventually { pair.first.hasClosed }, "The first is still open")
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertNil(pair.session.listeningSnapshot)
        XCTAssertTrue(pair.session.reader === pair.second)
        XCTAssertEqual(pair.session.continueSnapshot?.bookID, pair.secondBook.id)
    }

    /// Leaving the second book's screen before it plays closes it, and the
    /// first is as it was, playing.
    func testLeavingTheSecondUnplayedLeavesTheFirstAsItWas() throws {
        let pair = try makePlayingPair("PhonePairLeave")

        pair.session.leaveReader()

        XCTAssertTrue(pair.second.hasClosed)
        XCTAssertTrue(pair.session.reader === pair.first)
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertEqual(pair.session.snapshot?.bookID, pair.firstBook.id)
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "The first stopped")
    }

    /// Opening the book behind brings it forward, and the one on screen gives
    /// way; a third book takes the place of the one on screen, and the book
    /// behind stays.
    func testOpeningTheBookBehindOrAThirdKeepsTwoAtMost() throws {
        let pair = try makePlayingPair("PhonePairThird")
        let third = try pair.world.makeSilentAudioBook(title: "Third Volume", trackDurations: [5])

        let thirdReader = try XCTUnwrap(pair.session.open(third))
        XCTAssertTrue(pair.second.hasClosed, "Three readers were open")
        XCTAssertTrue(pair.session.reader === thirdReader)
        XCTAssertTrue(pair.session.listeningReader === pair.first)

        XCTAssertTrue(pair.session.open(pair.firstBook) === pair.first)
        XCTAssertTrue(thirdReader.hasClosed)
        XCTAssertTrue(pair.session.reader === pair.first)
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertFalse(pair.first.hasClosed)
    }

    /// A command from outside the screens, such as an action in Shortcuts
    /// (FR128), reaches the book heard behind the screen, and the one on
    /// screen once the listener has paused the other, as the app's own
    /// commands do.
    func testACommandFromOutsideReachesTheBookHeardAndElseTheOneOnScreen() throws {
        let pair = try makePlayingPair("PhonePairReach")
        XCTAssertTrue(pair.session.readerInReach === pair.first)

        pair.first.pause()
        XCTAssertTrue(pair.session.readerInReach === pair.second)

        pair.session.closeBook(id: pair.secondBook.id)
        XCTAssertTrue(pair.session.readerInReach === pair.first)
        pair.session.closeBook(id: pair.firstBook.id)
        XCTAssertNil(pair.session.readerInReach)
    }

    /// Siri pauses the book heard so as to hear the command, which still means
    /// that book: Continue Listening plays it, never the one on screen, which
    /// would close it.
    func testACommandToSiriReachesTheBookThatSiriPaused() throws {
        let pair = try makePlayingPair("PhonePairSiri")
        pair.first.pause()
        pair.session.interruption.pausedReaderID = { pair.first.readerID }
        XCTAssertTrue(pair.session.readerInReach === pair.first)

        XCTAssertTrue(pair.session.playFromAnywhere())
        XCTAssertTrue(eventually(within: 30) { pair.first.isPlaybackActivelyAdvancing }, "The book heard didn't play on")
        XCTAssertFalse(pair.second.isPlaybackUnderWay)
        XCTAssertTrue(pair.session.listeningReader === pair.first)
    }

    /// The same pause leaves nothing for Pause to pause, and the book would
    /// play on as Siri goes, unless Pause takes that back too.
    func testPauseThroughSiriKeepsTheBookPausedAsSiriGoes() throws {
        let pair = try makePlayingPair("PhonePauseSiri")
        var policy = PhoneAudioEventPolicy()
        pair.session.interruption.cancelResume = { policy.listenerPaused() }
        let readerID = pair.first.readerID
        let began = PhoneAudioEvent.interruptionBegan(becauseRouteDisconnected: false)
        XCTAssertEqual(policy.respond(to: began, bookCountsAsPlaying: true, readerID: readerID), .pauseAndSave)
        pair.first.pause()

        pair.session.pauseFromAnywhere()

        let ended = PhoneAudioEvent.interruptionEnded(shouldResume: true)
        XCTAssertEqual(policy.respond(to: ended, bookCountsAsPlaying: false, readerID: readerID), .nothing)
    }

    // MARK: - Closing One Book

    /// Removing the book that plays on behind the screen closes it alone: the
    /// book on screen stays open, with nothing behind it any more, and is the
    /// one kept for the next launch (board message #5368: both readers used
    /// to close).
    func testClosingTheBookBehindLeavesTheBookOnScreenOpen() throws {
        let pair = try makePlayingPair("PhoneCloseBehind")

        pair.session.closeBook(id: pair.firstBook.id)

        XCTAssertTrue(pair.first.hasClosed, "The book behind is still open")
        XCTAssertFalse(pair.second.hasClosed, "The book on screen closed with it")
        XCTAssertTrue(pair.session.reader === pair.second)
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertNil(pair.session.listeningSnapshot)
        XCTAssertEqual(pair.session.snapshot?.bookID, pair.secondBook.id)
        XCTAssertEqual(
            pair.preferences.string(forKey: PhoneSession.reopenBookKey), pair.secondBook.id.uuidString,
            "The next launch should reopen the book that is left"
        )
    }

    /// Removing the book on screen closes it alone: the book that plays behind
    /// it comes forward and goes on playing.
    func testClosingTheBookOnScreenBringsTheBookBehindForward() throws {
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let pair = try makePlayingPair("PhoneCloseOnScreen", nowPlaying: media)
        XCTAssertEqual(media.focusedOwnerID, pair.second.nowPlayingService.ownerID, "The book on screen isn't focused to begin with")

        // The reader model follows both publishers. It must see the old reader closed
        // before the book behind leaves its slot and appears on screen.
        var published: [UUID?] = []
        let handoff = pair.session.$listeningReader.dropFirst().merge(with: pair.session.$reader.dropFirst())
            .sink { reader in
                XCTAssertTrue(pair.second.hasClosed)
                published.append(reader?.book.id)
            }
        pair.session.closeBook(id: pair.secondBook.id)
        handoff.cancel()
        XCTAssertEqual(published, [nil, pair.firstBook.id])

        // A remote Play reaches the book that came forward.
        XCTAssertEqual(media.focusedOwnerID, pair.first.nowPlayingService.ownerID, "The book that came forward is not focused")

        XCTAssertTrue(pair.second.hasClosed, "The book on screen is still open")
        XCTAssertFalse(pair.first.hasClosed, "The book behind closed with it")
        XCTAssertTrue(pair.session.reader === pair.first)
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertEqual(pair.session.snapshot?.bookID, pair.firstBook.id)
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "The book that plays on stopped")
    }

    /// With a single book open, closing it leaves no reader and nothing to
    /// reopen.
    func testClosingTheOnlyOpenBookLeavesNothingOpen() throws {
        let world = try makeIntegrationWorld("PhoneCloseOnly")
        let book = try world.makeSilentAudioBook(title: "Lone Volume", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneCloseOnly")
        let session = makeSession(in: world, preferences: preferences)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)

        session.closeBook(id: book.id)

        XCTAssertTrue(reader.hasClosed)
        XCTAssertNil(session.reader)
        XCTAssertNil(session.snapshot)
        XCTAssertNil(preferences.string(forKey: PhoneSession.reopenBookKey), "A closed book is still kept for reopening")
    }

    /// Closing a book that isn't open touches neither reader.
    func testClosingABookThatIsNotOpenChangesNothing() throws {
        let pair = try makePlayingPair("PhoneCloseOther")
        let other = try pair.world.makeSilentAudioBook(title: "Shelved Volume", trackDurations: [5])

        pair.session.closeBook(id: other.id)

        XCTAssertFalse(pair.first.hasClosed)
        XCTAssertFalse(pair.second.hasClosed)
        XCTAssertTrue(pair.session.reader === pair.second)
        XCTAssertTrue(pair.session.listeningReader === pair.first)
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing)
    }

    /// Deleting a book closes its reader before its files go, whichever
    /// screen asked, such as Settings' Find Duplicate Books (FR91): the
    /// deleted copy would otherwise play on, with no row to stop it from. The
    /// other open book stays as it was.
    func testDeletingTheBookThatPlaysClosesItsReaderFirst() throws {
        let pair = try makePlayingPair("PhoneDeletePlaying")
        var wasClosedWhenItsFilesWent: Bool?

        let outcome = pair.world.library.removeBooksAndDeleteReturningOutcome([pair.firstBook], deletePackage: { _ in
            wasClosedWhenItsFilesWent = pair.first.hasClosed
        })

        XCTAssertTrue(outcome.succeeded, "\(outcome)")
        XCTAssertEqual(wasClosedWhenItsFilesWent, true)
        XCTAssertNil(pair.world.library.bookByID(pair.firstBook.id))
        XCTAssertNil(pair.session.listeningReader)
        XCTAssertFalse(pair.second.hasClosed, "The other open book closed with it")
        XCTAssertTrue(pair.session.reader === pair.second)
    }

    /// The question before a deletion names the book that plays, also behind
    /// the screen, as one that stops (B184), and says of one that is only
    /// open that it closes (B273).
    func testADeletionsQuestionSaysWhatStopsAndCloses() throws {
        let pair = try makePlayingPair("PhoneDeleteQuestion")
        let library = pair.world.library

        XCTAssertEqual(
            library.deletionMessage("It goes.", deleting: [pair.secondBook]),
            "It goes. “\(pair.secondBook.title)”, which is open, closes."
        )
        XCTAssertEqual(
            library.deletionMessage("They go.", deleting: [pair.secondBook, pair.firstBook]),
            "They go. “\(pair.firstBook.title)” stops playing and closes; 1 other open book closes."
        )
        pair.session.closeBook(id: pair.firstBook.id)
        XCTAssertNil(pair.session.playingBookID)
    }

    /// A checked book may still be playing behind another one. The
    /// shared removal owns the only close, after Edit Mode validates.
    func testEditModeClosesOnlyTheConfirmedReaderOnce() throws {
        let pair = try makePlayingPair("PhoneEditDelete")
        let library = pair.world.library
        let rows = PhoneLibraryFixture.rows(of: library, at: LibraryLocation(category: .allItems, folderPath: ""))
        rows.toggleEditing(selecting: pair.firstBook.id)
        let books = try XCTUnwrap(rows.editBar?.selected)
        let request = rows.removalQuestion(for: books, syncIsOn: false)
        var closed: [UUID] = []
        let close = library.readerCloser
        library.readerCloser = { id in
            closed.append(id)
            close(id)
        }
        defer { library.readerCloser = close }
        let result = rows.removeConfirmed(request, syncIsOn: false) { chosen in
            XCTAssertFalse(pair.first.hasClosed)
            return library.removeBooksAndDeleteReturningOutcome(chosen) { _ in
                XCTAssertTrue(pair.first.hasClosed)
            }
        }
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(closed, [pair.firstBook.id])
        XCTAssertFalse(pair.second.hasClosed)
        XCTAssertNil(rows.editSelection)
    }

    /// Delete Everything closes every book open from the folder, the one on
    /// screen and the one playing behind it.
    func testDeletingAFolderClosesTheBooksOpenFromIt() throws {
        let pair = try makePlayingPair("PhoneDeleteFolder")
        let config = ConfigService.shared
        let movedToTrash = config.config.moveToTrashInsteadOfDeleting
        // For good, as on an iPhone, so nothing reaches the real Trash.
        config.config.moveToTrashInsteadOfDeleting = false
        defer { config.config.moveToTrashInsteadOfDeleting = movedToTrash }
        let folder = BookFolder(name: pair.world.folder.path)
        pair.world.library.library.folders = [folder]

        pair.world.library.removeFolderAndEverything(folder)

        XCTAssertFalse(pair.world.library.showError, pair.world.library.errorMessage ?? "")
        XCTAssertTrue(pair.world.library.library.books.isEmpty)
        XCTAssertTrue(pair.first.hasClosed, "The deleted book behind the screen plays on")
        XCTAssertTrue(pair.second.hasClosed, "The deleted book on screen is still open")
        XCTAssertNil(pair.session.reader)
        XCTAssertNil(pair.session.listeningReader)
    }

    /// Remove Download of the book that plays proves its copy while it plays on, then closes its reader and takes its files
    /// (B192). The removal is the app's own, which asks the library from inside its storage work. The other open book stays
    /// open.
    func testRemoveDownloadClosesTheReaderOfThePlayingBook() throws {
        let pair = try makePlayingPair("PhoneRemoveDownload")
        let library = pair.world.library
        let backedUp = try BackedUpBooks(self, label: "Phone", packages: [pair.firstBook.id: pair.firstBook.tmbDirectory])
        library.cloudCommands = backedUp.commands
        let saidBefore = VoiceOverAnnouncer.recordedAnnouncements.count
        let result = LibraryCloudWording.removalFinished(removed: [pair.firstBook.title], refused: [], provider: .iCloudDrive)
        var refusal: LibraryCloudRefusal?
        Task { refusal = await library.cloudCommands.removeDownloads(of: [pair.firstBook], in: library, from: nil) }

        XCTAssertTrue(
            eventually(within: 30) {
                refusal != nil || VoiceOverAnnouncer.recordedAnnouncements.dropFirst(saidBefore).contains { $0.message == result }
            },
            "Remove Download never said what came of it"
        )
        XCTAssertNil(refusal, refusal?.message ?? "")
        XCTAssertTrue(pair.first.hasClosed, "The book whose files went plays on")
        XCTAssertEqual(backedUp.states.state(of: pair.firstBook.id), .inCloud)
        XCTAssertFalse(FileManager.default.fileExists(atPath: pair.firstBook.filePath))
        XCTAssertFalse(pair.second.hasClosed, "The other open book closed with it")
    }

    // MARK: - Engaging

    /// A mistaken double-tap on a row leaves the book as it was: still "New",
    /// unopened, and not the last opened, once its screen is left.
    func testAMistakenOpenLeavesTheBookAsItWas() throws {
        let world = try makeIntegrationWorld("PhoneMistake")
        preserveLastOpenedBook()
        let earlier = try world.makeSilentAudioBook(title: "Earlier Volume", trackDurations: [5])
        let mistaken = try world.makeSilentAudioBook(title: "Mistaken Volume", trackDurations: [5])
        ConfigService.shared.config.lastOpenedBookID = earlier.id.uuidString
        let session = makeSession(in: world)

        let reader = try XCTUnwrap(session.open(mistaken))
        waitForReaderToLoad(reader)
        session.leaveReader()

        XCTAssertTrue(reader.hasClosed, "A book opened by mistake stays in the Continue row")
        XCTAssertNil(session.reader)
        XCTAssertEqual(world.library.bookByID(mistaken.id)?.isUnopened, true, "The book lost New and Unopened")
        XCTAssertEqual(ConfigService.shared.config.lastOpenedBookID, earlier.id.uuidString, "The last opened book changed")
    }

    /// A book counts as opened once engaged; one engaged and not played stays
    /// open as its screen is left.
    func testABookCountsAsOpenedWhenEngaged() throws {
        let world = try makeIntegrationWorld("PhoneEngaged")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)

        session.noteBookEngaged()
        session.leaveReader()

        XCTAssertFalse(reader.hasClosed, "An engaged book closed as its screen was left")
        XCTAssertEqual(world.library.bookByID(book.id)?.isUnopened, false)
    }

    // MARK: - The Magic Tap

    /// With a book audible behind the one on screen, the magic tap pauses it;
    /// from silence, the next plays the book on screen. With no formatted
    /// text on screen there is no place of VoiceOver's to play from (FR78),
    /// so the tap is Play/Pause from anywhere, as it always was.
    func testTheMagicTapPausesWhatIsAudibleThenPlaysTheBookOnScreen() throws {
        let pair = try makePlayingPair("PhoneTapPair")

        XCTAssertTrue(pair.session.performMagicTap())
        XCTAssertTrue(eventually(within: 30) { !pair.first.isPlaybackActivelyAdvancing }, "The audible book played on")
        XCTAssertFalse(pair.second.isPlaybackUnderWay, "The tap played the book on screen")

        XCTAssertTrue(pair.session.performMagicTap())
        XCTAssertTrue(eventually(within: 30) { pair.session.snapshot?.isPlaying == true }, "Never played")
        XCTAssertEqual(pair.session.snapshot?.bookID, pair.secondBook.id)
    }

    /// With no reader open, the magic tap opens the book in reach, here the
    /// last opened, and plays it once it has loaded.
    func testTheMagicTapOpensAndPlaysTheBookInReach() throws {
        let world = try makeIntegrationWorld("PhoneTapLast")
        preserveLastOpenedBook()
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let session = makeSession(in: world)

        XCTAssertTrue(session.performMagicTap())

        let reader = try XCTUnwrap(session.reader, "No reader opened")
        XCTAssertEqual(reader.book.id, book.id)
        XCTAssertTrue(session.playWhenLoaded, "The press was not kept for the load's end")
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "Never played")
    }

    /// With no book in reach, the magic tap answers false, so that the
    /// system's fallback runs, and opens nothing.
    func testTheMagicTapAnswersFalseWithNoBookInReach() throws {
        let world = try makeIntegrationWorld("PhoneTapNone")
        preserveLastOpenedBook()
        _ = try world.makeSilentAudioBook(title: "Never Opened", trackDurations: [5])
        let session = makeSession(in: world)
        ConfigService.shared.config.lastOpenedBookID = UUID().uuidString

        XCTAssertNil(session.bookInReach)
        XCTAssertFalse(session.performMagicTap())
        XCTAssertNil(session.reader)
    }

    /// With the last opened book gone, the book in reach is the row opened most
    /// recently.
    func testTheBookInReachFallsToTheNewestOpenedRow() throws {
        let world = try makeIntegrationWorld("PhoneInReach")
        preserveLastOpenedBook()
        let older = try world.makeSilentAudioBook(title: "Older Volume", trackDurations: [5])
        let newer = try world.makeSilentAudioBook(title: "Newer Volume", trackDurations: [5])
        for (book, opened) in [(older, Date(timeIntervalSinceNow: -86_400)), (newer, Date(timeIntervalSinceNow: -60))] {
            let index = try XCTUnwrap(world.library.library.books.firstIndex { $0.id == book.id })
            world.library.library.books[index].lastOpened = opened
        }
        ConfigService.shared.config.lastOpenedBookID = UUID().uuidString
        let session = makeSession(in: world)

        XCTAssertEqual(session.bookInReach?.id, newer.id)
    }

    /// The magic tap on a finished book does what Play does there: says
    /// "Finished: <title>", as the user decided on October 10, 2026, and leaves
    /// the book at its end. It is not a finished book's request to go on, which
    /// would start the book over without a word.
    func testTheMagicTapOnAFinishedBookSaysWhatPlaySays() throws {
        let world = try makeIntegrationWorld("PhoneTapFinished")
        preserveLastOpenedBook()
        // A place past the last chapter's end opens at the book's end, finished.
        let book = try world.makeSilentAudioBook(
            title: "Harbour Soundings",
            trackDurations: [5],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 1_000)
        )
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let session = makeSession(in: world)

        let recorder = recordingAnnouncements {
            XCTAssertTrue(session.togglePlayPauseFromAnywhere())
            XCTAssertTrue(eventually(within: 30) { session.reader?.isLoading == false }, "Never loaded")
            spinMainRunLoop(for: 0.2)
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Finished: Harbour Soundings"])
        let reader = try XCTUnwrap(session.reader)
        XCTAssertTrue(reader.cursorRestsAtEnd, "The book moved from its end")
        XCTAssertFalse(reader.isPlaybackUnderWay, "The book played")
    }

    // MARK: - Commands from Outside the App (FR128)

    /// Continue Listening in Shortcuts only ever plays: asked twice, it leaves
    /// the book playing, and the play that waits for its load waiting. Pause
    /// takes both back.
    func testContinueListeningNeverPausesAndPauseLeavesNothingToPlay() throws {
        let world = try makeIntegrationWorld("PhoneContinuePause")
        preserveLastOpenedBook()
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [30])
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let session = makeSession(in: world)

        XCTAssertTrue(session.playFromAnywhere(), "The book last read was not opened")
        XCTAssertTrue(session.playFromAnywhere())
        XCTAssertTrue(session.playWhenLoaded, "Asked twice, the play was taken back")
        session.pauseFromAnywhere()
        XCTAssertFalse(session.playWhenLoaded, "Pause left the play waiting")
        let reader = try XCTUnwrap(session.reader)
        waitForReaderToLoad(reader)
        spinMainRunLoop(for: 0.2)
        XCTAssertFalse(reader.isPlaybackUnderWay, "The play taken back still played")

        XCTAssertTrue(session.playFromAnywhere())
        XCTAssertTrue(eventually(within: 30) { reader.isPlaybackActivelyAdvancing }, "Never played")
        XCTAssertTrue(session.playFromAnywhere())
        XCTAssertTrue(reader.isPlaybackUnderWay, "Asked twice, the book was paused")
        session.pauseFromAnywhere()
        XCTAssertFalse(reader.isPlaybackUnderWay, "Pause left the book playing")
    }

    /// With no book ever read there is none to go on with, which the action
    /// then says.
    func testContinueListeningSaysWhenThereIsNoBook() throws {
        let world = try makeIntegrationWorld("PhoneContinueNothing")
        preserveLastOpenedBook()
        ConfigService.shared.config.lastOpenedBookID = ""
        XCTAssertFalse(makeSession(in: world).playFromAnywhere())
    }

    /// Has the actions of Shortcuts and Siri reach `session`, as the iPhone's
    /// app has them reach its own.
    private func installActions(over session: PhoneSession, in world: IntegrationWorld) {
        AppActions.install(AppActions.App(
            readerInReach: { session.readerInReach }, library: { world.library },
            playFromAnywhere: { session.playFromAnywhere() }, aPlayWaits: { session.aPlayWaits }
        ))
        addTeardownBlock { @MainActor in AppActions.install(AppActions.App()) }
    }

    /// The action ends only once the book that it opened plays. An iPhone that
    /// is locked may let no book begin later, and the next action of a
    /// shortcut needs the book's reader.
    func testContinueListeningEndsOnceTheBookItOpensPlays() async throws {
        let world = try makeIntegrationWorld("PhoneContinueWaits")
        preserveLastOpenedBook()
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [30])
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let loads = holdLoads()
        loadQueue = loads.queue
        let session = makeSession(in: world)
        installActions(over: session, in: world)

        let action = Task { @MainActor in
            _ = try await ContinueListeningIntent().perform()
            return session.reader?.isPlaybackUnderWay
        }
        let isOpen = await eventually { session.reader != nil }
        XCTAssertTrue(isOpen, "The book last read was not opened")
        loads.letRead()

        let plays = try await action.value
        XCTAssertEqual(plays, true, "The action ended before the book played")
    }

    /// When nothing plays, the action says why, as Play does: of a book at its
    /// end, of one whose file is gone, and of one that asks for its password.
    func testContinueListeningSaysWhyNothingPlays() async throws {
        let world = try makeIntegrationWorld("PhoneContinueWhy")
        preserveLastOpenedBook()
        let finished = try world.makeSilentAudioBook(
            title: "Harbour Soundings",
            trackDurations: [5],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 1_000)
        )
        let missing = Book(
            title: "Missing Volume", format: .txt, filePath: "/nonexistent/\(UUID().uuidString).txt", md5Hash: UUID().uuidString
        )
        let locked = Book(
            title: "Sealed Volume", format: .pdf, filePath: try makeLockedPDF().path, md5Hash: UUID().uuidString
        )
        world.library.library.addBook(missing)
        world.library.library.addBook(locked)
        let session = makeSession(in: world)
        installActions(over: session, in: world)

        for book in [missing, locked, finished] {
            ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
            let words = await refusal { _ = try await ContinueListeningIntent().perform() }
            let reader = try XCTUnwrap(session.reader)
            XCTAssertEqual(reader.book.id, book.id)
            switch book.id {
            case missing.id: XCTAssertEqual(words, try XCTUnwrap(reader.loadErrorMessage))
            case locked.id: XCTAssertEqual(words, "This book is locked. Open it and enter its password.")
            default: XCTAssertEqual(words, "Finished: Harbour Soundings")
            }
            if book.id != finished.id { session.closeReader() }
        }

        // Asked again with the finished book open, the action alone says it.
        var words: String?
        let heard = await recordingAnnouncementsWhileAwaiting {
            words = await refusal { _ = try await ContinueListeningIntent().perform() }
        }
        XCTAssertEqual(words, "Finished: Harbour Soundings")
        XCTAssertEqual(heard.announcements.map(\.message), [], "VoiceOver said it too")
    }

    // MARK: - Play While Loading

    /// A press while the book loads waits for the load to end; a second takes
    /// it back.
    func testAPressWhileLoadingWaitsForTheLoad() throws {
        let world = try makeIntegrationWorld("PhonePressLoading")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        XCTAssertTrue(reader.isLoading, "The load should still be under way")

        session.togglePlayPause()
        XCTAssertTrue(session.playWhenLoaded)
        session.togglePlayPause()
        XCTAssertFalse(session.playWhenLoaded, "A second press did not take it back")
        session.play()
        XCTAssertTrue(session.playWhenLoaded, "A remote Play while loading was lost")

        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The press was lost")
        XCTAssertFalse(session.playWhenLoaded)
    }

    /// Two presses while loading leave the book at rest.
    func testTwoPressesWhileLoadingLeaveTheBookAtRest() throws {
        let world = try makeIntegrationWorld("PhonePressTwice")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))

        session.togglePlayPause()
        session.togglePlayPause()
        waitForReaderToLoad(reader)
        spinMainRunLoop(for: 0.2)

        XCTAssertFalse(reader.isPlaybackUnderWay, "The press taken back still played")
    }

    /// A press while a book loads that a finished book asked for means stop:
    /// that book was about to play.
    func testAPressWhileLoadingStopsABookAboutToPlay() throws {
        let world = try makeIntegrationWorld("PhonePressRequest")
        let previous = try world.makeSilentAudioBook(title: "Previous Volume", trackDurations: [5])
        let book = try world.makeSilentAudioBook(title: "Next Volume", trackDurations: [5, 5])
        world.autoplayRequests.request(for: book.id, from: previous.id)
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))

        session.togglePlayPause()

        XCTAssertFalse(world.autoplayRequests.hasRequest(for: book.id), "The request still waits")
        waitForReaderToLoad(reader)
        spinMainRunLoop(for: 0.2)
        XCTAssertFalse(reader.isPlaybackUnderWay, "The book played though the press said stop")
    }

    /// A book that could not load has nothing to play: the press that waited
    /// for it is dropped.
    func testAPressWaitingForABookThatCannotLoadIsDropped() throws {
        let world = try makeIntegrationWorld("PhonePressFailure")
        let book = Book(
            title: "Missing Volume",
            format: .txt,
            filePath: "/nonexistent/\(UUID().uuidString).txt",
            md5Hash: UUID().uuidString
        )
        world.library.library.addBook(book)
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))

        session.togglePlayPause()
        waitForReaderToLoad(reader)
        spinMainRunLoop(for: 0.2)

        XCTAssertNotNil(reader.loadErrorMessage, "The book should have failed to load")
        XCTAssertFalse(session.playWhenLoaded)
        XCTAssertFalse(reader.isPlaybackUnderWay)
    }

    /// A press waits 20 minutes for its book, and no longer: a download, or a
    /// password panel left open, can end hours later, with the listener asleep
    /// or gone. The book then opens, and is silent.
    func testAPressWaitsTwentyMinutesForItsBookAtMost() throws {
        let world = try makeIntegrationWorld("PhonePressAge")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        for (seconds, plays) in [(1200, true), (1201, false)] {
            var now = Date()
            let loads = holdLoads()
            loadQueue = loads.queue
            let session = makeSession(in: world, requests: ReaderAutoplayRequests(now: { now }))
            let reader = try XCTUnwrap(session.open(book))
            session.togglePlayPause()

            now += TimeInterval(seconds)

            XCTAssertEqual(session.playWhenLoaded, plays, "after \(seconds) seconds")
            loads.letRead()
            waitForReaderToLoad(reader)
            XCTAssertEqual(eventually(within: plays ? 30 : 0.2) { reader.isPlaybackUnderWay }, plays, "after \(seconds) seconds")
            session.closeReader()
        }
    }

    /// A recording that begins takes back the play a book still waits for, a
    /// press's or a finished book's, as it pauses the books that play: refused
    /// as the book loaded, the play had the reason spoken into the take.
    func testARecordingTakesBackThePlaysThatWait() throws {
        for isPressed in [true, false] {
            let context = isPressed ? "a press of Play" : "a finished book's request"
            let world = try makeIntegrationWorld("PhoneRecordingWaits\(isPressed)")
            let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
            let loads = holdLoads()
            loadQueue = loads.queue
            let session = makeSession(in: world)
            if !isPressed { world.autoplayRequests.request(for: book.id, from: UUID()) }
            let reader = try XCTUnwrap(session.open(book))
            if isPressed { session.togglePlayPause() }

            session.dropWaitingPlays()
            loads.letRead()
            waitForReaderToLoad(reader)

            XCTAssertFalse(eventually(within: 0.2) { reader.isPlaybackUnderWay }, "\(context): the book played")
            session.closeReader()
        }
    }

    /// A download that fails or is cancelled drops the press that waited for
    /// its book too, though the reader counts as loading until its Try Again or
    /// Download, which then only opens the book. The book heard behind it keeps
    /// the sleep timer, and Back returns to it. The book is no longer marked as
    /// opening either, which the next launch takes for a crash.
    func testAPressWaitingForADownloadThatEndsWithoutTheBookIsDropped() throws {
        preserveSleepTimers()
        for (index, phase) in [ReaderCloudPhase.notDownloaded, .failed(.partNotOnThisMac), .waitingForSync].enumerated() {
            loadQueue = nil
            let pair = try makePlayingPair("PhonePressDownload\(index)")
            let loads = holdLoads()
            loadQueue = loads.queue
            let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
            let timer = startTimer(in: loading)
            PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: loading)
            XCTAssertTrue(pair.session.playWhenLoaded, "\(phase): the press was not kept")
            let opening = { pair.preferences.string(forKey: PhoneSession.openingBookKey) }
            XCTAssertEqual(opening(), loading.book.id.uuidString, "\(phase): not marked as opening")

            // As a download that ends so leaves its reader.
            loading.cloudPhase = phase
            XCTAssertFalse(pair.session.playWhenLoaded, "\(phase): the press still waits")
            XCTAssertNil(opening(), "\(phase): the next launch would say that TextMouth closed while opening it")
            pair.session.togglePlayPause()
            XCTAssertFalse(pair.session.playWhenLoaded, "\(phase): a press waits for a book that is not coming")
            assertTimer(timer, isOf: pair.first, "\(phase)")

            // As Try Again leaves it, and this time the book is read.
            loading.cloudPhase = nil
            loads.letRead()
            waitForReaderToLoad(loading)
            XCTAssertFalse(eventually(within: 0.2) { loading.isPlaybackUnderWay }, "\(phase): Try Again played the book")
            XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "\(phase): the book heard stopped")
            pair.session.leaveReader()
            XCTAssertTrue(loading.hasClosed, "\(phase): Back kept the book")
            assertTimer(timer, isOf: pair.first, "\(phase), once Back has left the book")
            pair.session.closeReader()
        }
    }

    // MARK: - Going On to the Next Book

    /// A book's end asks for the next by notification: the new reader is made,
    /// the old closed, and the new claims the request as it loads, so it plays.
    /// Nothing asks the navigation to change, and the hold ends with the load.
    func testTheNextBookOpensAndPlaysThroughTheNotification() throws {
        let folder = try makeFolderWorld("PhoneNext")
        let session = makeSession(in: folder.world)
        var holds: [String] = []
        var ended = 0
        session.beginHold = { name in
            holds.append(name)
            return { ended += 1 }
        }
        let shown = recordScreenRequests(of: session)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)

        first.handleEndOfBook()

        XCTAssertTrue(
            eventually(within: 30) { session.reader?.book.id == folder.second.id },
            "Continue to Next Book said its book's name, and nothing started"
        )
        XCTAssertTrue(first.hasClosed, "The finished book's reader is still open")
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The next book never played")
        XCTAssertFalse(folder.world.autoplayRequests.hasRequest(for: folder.second.id), "The request was not claimed")
        XCTAssertEqual(session.bookToReopenAtLaunch?.id, folder.second.id)
        XCTAssertTrue(shown().isEmpty, "A listener in the Library stays there")
        XCTAssertEqual(holds.count, 1, "The hand-over was not held")
        XCTAssertTrue(eventually { ended >= 1 }, "The hold never ended")
    }

    /// TextMouth stays the Now Playing app through the hand-over (F1): as the
    /// old reader closes, the new one's item is already there, paused, and the
    /// system is left showing it, not nothing.
    func testTheNextBookKeepsTextMouthTheNowPlayingApp() throws {
        let folder = try makeFolderWorld("PhoneNextNowPlaying")
        var shownItems: [NowPlayingItem?] = []
        let media = NowPlayingService(
            installsSystemIntegrations: false,
            diagnosticSink: { _ in },
            systemNowPlaying: { shownItems.append($0) }
        )
        let session = makeSession(in: folder.world, nowPlaying: media)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The first never played")

        first.handleEndOfBook()
        XCTAssertTrue(eventually(within: 30) { first.hasClosed }, "The hand-over never happened")

        let lastShown = try XCTUnwrap(shownItems.last, "Nothing was ever shown")
        XCTAssertEqual(lastShown?.title, "B Volume", "The system was left showing nothing, or the old book")
        let firstOfNext = try XCTUnwrap(shownItems.firstIndex { $0?.title == "B Volume" })
        XCTAssertFalse(shownItems[firstOfNext...].contains { $0 == nil }, "The system showed nothing after the next book")
    }

    // MARK: - A Play That Wakes the App, the Press That Waits, and Focus

    /// A lock-screen Play that opens the book in reach holds the app until the
    /// book has loaded, as a hand-over does, and the hold ends with the load.
    func testARemotePlayThatOpensABookHoldsTheAppUntilItLoads() throws {
        let world = try makeIntegrationWorld("PhoneRemoteHold")
        preserveLastOpenedBook()
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString
        let session = makeSession(in: world)
        var holds: [String] = []
        var ended = 0
        session.beginHold = { name in
            holds.append(name)
            return { ended += 1 }
        }

        XCTAssertTrue(session.togglePlayPauseFromAnywhere())

        XCTAssertEqual(holds.count, 1, "The load was not held")
        XCTAssertEqual(ended, 0, "The hold ended before the load")
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "Never played")
        XCTAssertTrue(eventually { ended == 1 }, "The hold never ended, or ended twice")
    }

    /// A Play that wakes the app reads the book from the Reading List again
    /// when it was read from it as the app was left, and so at the list's own
    /// speed (FR23); a book kept as any book stays one.
    func testARemotePlayReadsTheBookAsItWasRead() throws {
        let world = try makeIntegrationWorld("PhoneRemoteList")
        preserveLastOpenedBook()
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        world.library.library.readingList = ReadingList(bookIDs: [book.id])
        world.library.setPlaybackScope(PlaybackScope(audio: PlaybackChoices(speed: 2)), of: .readingList)
        world.settings.defaultAudioSpeed = 1.2
        ConfigService.shared.config.lastOpenedBookID = book.id.uuidString

        for (fromList, speed) in [(true, 2), (false, 1.2)] {
            let preferences = makeSandboxedPreferences("PhoneRemoteList\(fromList)")
            preferences.set(book.id.uuidString, forKey: PhoneSession.reopenBookKey)
            preferences.set(fromList, forKey: PhoneSession.reopenFromReadingListKey)
            let session = makeSession(in: world, preferences: preferences)

            XCTAssertTrue(session.togglePlayPauseFromAnywhere())

            let reader = try XCTUnwrap(session.reader)
            XCTAssertEqual(reader.isOpenedFromReadingList, fromList)
            XCTAssertEqual(reader.audioSpeed, speed, accuracy: 0.001)
            session.closeReader()
        }
    }

    /// A Play with no book to open begins no hold that is left running.
    func testARemotePlayWithNoBookInReachLeavesNoHold() throws {
        let world = try makeIntegrationWorld("PhoneRemoteNoHold")
        preserveLastOpenedBook()
        let session = makeSession(in: world)
        ConfigService.shared.config.lastOpenedBookID = UUID().uuidString
        var begun = 0
        var ended = 0
        session.beginHold = { _ in
            begun += 1
            return { ended += 1 }
        }

        XCTAssertFalse(session.togglePlayPauseFromAnywhere())

        XCTAssertEqual(begun, ended, "A hold was left running")
    }

    /// The guard against a book that closes the app is read as the session is
    /// made: the mark a run writes for its own opening is never taken for a
    /// crash, as a lock-screen Play's was before the first activation.
    func testAnOpeningThisRunIsNotTakenForACrash() throws {
        let world = try makeIntegrationWorld("PhoneOwnMark")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let preferences = makeSandboxedPreferences("PhoneOwnMark")
        let session = makeSession(in: world, preferences: preferences)

        _ = try XCTUnwrap(session.open(book))
        XCTAssertEqual(preferences.string(forKey: PhoneSession.openingBookKey), book.id.uuidString)

        XCTAssertEqual(session.takeReopeningAtLaunch(fileOpened: true), .nothing)
        XCTAssertEqual(
            preferences.string(forKey: PhoneSession.openingBookKey), book.id.uuidString,
            "This run's mark was cleared as a crash"
        )
    }

    /// A press that waits for the load keeps the book open through Back.
    func testBackKeepsABookWhosePlayWaitsForTheLoad() throws {
        let world = try makeIntegrationWorld("PhoneBackWaiting")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        XCTAssertTrue(reader.isLoading)

        session.togglePlayPause()
        session.leaveReader()

        XCTAssertTrue(session.reader === reader, "Back closed the book that was to play")
        XCTAssertFalse(reader.hasClosed)
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The press was lost")
    }

    /// The book on screen is the one a remote Play reaches, not an older book
    /// behind it.
    func testTheBookOnScreenIsTheFocusedOwnerOfRemotePlay() throws {
        let folder = try makeFolderWorld("PhoneFocus")
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let session = makeSession(in: folder.world, nowPlaying: media)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true })

        let second = try XCTUnwrap(session.open(folder.second))
        XCTAssertEqual(media.focusedOwnerID, second.nowPlayingService.ownerID, "The new book on screen is not focused")

        session.leaveReader()
        XCTAssertEqual(media.focusedOwnerID, first.nowPlayingService.ownerID, "The book that came back is not focused")
    }

    // MARK: - Is Any Book Playing

    /// A book playing behind an unplayed one counts: both snapshots are read.
    func testAnyBookPlayingReadsBothSnapshots() throws {
        let pair = try makePlayingPair("PhonePlayingAny")

        XCTAssertNotEqual(pair.session.snapshot?.isPlaying, true)
        XCTAssertTrue(pair.session.isAnyBookPlaying, "The book behind was not counted")
    }

    /// A book going on behind the one on screen goes on there: the next book
    /// takes its place behind, and the book on screen stays.
    func testTheNextBookOfTheBookBehindGoesOnBehind() throws {
        let folder = try makeFolderWorld("PhoneNextBehind")
        let session = makeSession(in: folder.world)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The first never played")
        let onScreen = try XCTUnwrap(session.open(folder.third))
        waitForReaderToLoad(onScreen)

        first.handleEndOfBook()

        XCTAssertTrue(
            eventually(within: 30) { session.listeningReader?.book.id == folder.second.id },
            "The next book did not take the place behind"
        )
        XCTAssertTrue(session.reader === onScreen, "The book on screen was replaced")
        XCTAssertTrue(first.hasClosed)
    }

    /// Every reader the session makes is announced once, whichever slot it
    /// takes: the opened book, and the next book that goes straight behind
    /// the screen, which the life cycle's hooks once missed.
    func testEveryReaderMadeIsAnnouncedOnceWhateverSlotItTakes() throws {
        let folder = try makeFolderWorld("PhoneReaderMade")
        let session = makeSession(in: folder.world)
        var made: [ReaderViewModel] = []
        session.readerMade.sink { made.append($0) }.store(in: &subscriptions)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The first never played")
        let onScreen = try XCTUnwrap(session.open(folder.third))
        waitForReaderToLoad(onScreen)

        first.handleEndOfBook()

        XCTAssertTrue(
            eventually(within: 30) { session.listeningReader?.book.id == folder.second.id },
            "The next book did not take the place behind"
        )
        let behind = try XCTUnwrap(session.listeningReader)
        XCTAssertEqual(made.count, 3, "Each reader is announced once")
        XCTAssertTrue(made.contains { $0 === behind }, "The next book behind the screen was not announced")
        XCTAssertTrue(made.contains { $0 === onScreen })
    }

    /// A running sleep timer goes on with the next book, as the phone's one
    /// timer, which every reader of its session shares.
    func testASleepTimerGoesOnWithTheNextBook() throws {
        preserveSleepTimers()
        let folder = try makeFolderWorld("PhoneNextTimer")
        let session = makeSession(in: folder.world)
        let first = try XCTUnwrap(session.open(folder.first))
        waitForReaderToLoad(first)
        let timer = first.sleepTimerService
        timer.start(duration: .minutes(30), ownerID: first.readerID, onExpire: {})

        first.handleEndOfBook()
        XCTAssertTrue(eventually(within: 30) { session.reader?.book.id == folder.second.id }, "The next book never opened")
        let second = try XCTUnwrap(session.reader)
        waitForReaderToLoad(second)

        XCTAssertTrue(first.hasClosed)
        XCTAssertTrue(second.sleepTimerService === timer, "The phone's readers do not share its one timer")
        XCTAssertTrue(timer.isActive, "Closing the old reader stopped the timer")
        XCTAssertEqual(timer.ownerID, second.readerID, "The new reader did not take the timer")
        XCTAssertEqual(timer.duration, .minutes(30))
        assertSleepTimerShows(on: second, in: session, "the next book")
    }

    /// A request for the book already open leaves its reader to claim it.
    func testARequestForTheOpenBookLeavesItsReaderToClaimIt() throws {
        let world = try makeIntegrationWorld("PhoneNextOpen")
        let previous = try world.makeSilentAudioBook(title: "Previous Volume", trackDurations: [5])
        let book = try world.makeSilentAudioBook(title: "Next Volume", trackDurations: [5, 5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)

        let request = world.autoplayRequests.request(for: book.id, from: previous.id)
        world.notifications.post(name: .continueToNextBook, object: nil, userInfo: request.notificationUserInfo)

        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "The reader did not claim it")
        XCTAssertTrue(session.reader === reader)
    }

    /// Next in Folder's request opens the book, a turn after the post, and does
    /// not play it.
    func testARequestToOpenABookOpensItWithoutPlaying() throws {
        let world = try makeIntegrationWorld("PhoneOpenRequest")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let session = makeSession(in: world)

        world.notifications.post(name: .openBookWindow, object: book.id)
        XCTAssertNil(session.reader, "Handled inside the post, not a turn later")

        XCTAssertTrue(eventually { session.reader?.book.id == book.id }, "The book never opened")
        let reader = try XCTUnwrap(session.reader)
        waitForReaderToLoad(reader)
        spinMainRunLoop(for: 0.2)
        XCTAssertFalse(reader.isPlaybackUnderWay, "Opening alone played the book")
    }

    /// A notification posted off the main thread reaches the session safely, on
    /// the main actor: a main-actor closure run on another thread stops the app.
    func testARequestPostedOffTheMainThreadIsHandledOnTheMainActor() throws {
        let world = try makeIntegrationWorld("PhoneOffMain")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let center = world.notifications
        let bookID = book.id

        DispatchQueue.global().async {
            center.post(name: .openBookWindow, object: bookID)
        }

        XCTAssertTrue(eventually { session.reader?.book.id == bookID }, "The book never opened")
    }

    /// A book that has left the library opens nothing, keeps the book open, and
    /// leaves no request waiting.
    func testARequestForAMissingBookOpensNothing() throws {
        let world = try makeIntegrationWorld("PhoneMissing")
        let open = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(open))
        waitForReaderToLoad(reader)
        let missing = UUID()

        let request = world.autoplayRequests.request(for: missing, from: open.id)
        world.notifications.post(name: .continueToNextBook, object: nil, userInfo: request.notificationUserInfo)

        XCTAssertTrue(eventually { !world.autoplayRequests.hasRequest(for: missing) }, "The request still waits")
        XCTAssertTrue(session.reader === reader)
        XCTAssertFalse(reader.hasClosed)
    }

    /// An import that opens its book goes through `readerOpener`: the book
    /// opens, and the navigation is asked to show its screen; a book that is
    /// gone asks for nothing.
    func testTheLibrarysOpenerOpensTheBookAndAsksForItsScreen() throws {
        let world = try makeIntegrationWorld("PhoneOpener")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let shown = recordScreenRequests(of: session)

        world.library.readerOpener(book.id)
        world.library.readerOpener(UUID())

        XCTAssertEqual(session.reader?.book.id, book.id)
        XCTAssertEqual(shown(), [book.id])
    }

    // MARK: - The Snapshot

    /// The reader publishing, and its place moving, changes nothing a view of
    /// the session would hear. A check that the reader did publish keeps this
    /// from passing with nothing to do.
    func testThePlaceMovingPublishesNothing() throws {
        let world = try makeIntegrationWorld("PhoneSnapshotPlace")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5, 5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { session.snapshot?.isLoading == false })
        spinMainRunLoop(for: 0.1)

        var sessionPublishes = 0
        var readerPublishes = 0
        session.objectWillChange.sink { sessionPublishes += 1 }.store(in: &subscriptions)
        reader.objectWillChange.sink { readerPublishes += 1 }.store(in: &subscriptions)
        for offset in stride(from: 5, through: 45, by: 5) {
            reader.currentCharacterOffset = offset
            reader.objectWillChange.send()
            // Keep the cursor cadence and let ReaderSnapshot read this
            // offset before the next move or the check for no publication.
            spinMainRunLoop(for: 0.02)
            waitForMainQueueTurn()
        }

        XCTAssertGreaterThan(readerPublishes, 0, "The reader never published, so this checked nothing")
        XCTAssertEqual(sessionPublishes, 0, "A view of the session would redraw as the book's place moves")
    }

    /// While a book plays, with its reader publishing as it goes, a snapshot is
    /// published only when it differs from the last.
    func testTheSnapshotChangesOnlyAsPlayStartsAndStops() throws {
        let world = try makeIntegrationWorld("PhoneSnapshotPlay")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [30])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { session.snapshot?.isLoading == false })
        spinMainRunLoop(for: 0.1)

        var published: [PhoneReaderSnapshot] = []
        session.$snapshot.dropFirst().compactMap { $0 }.sink { published.append($0) }.store(in: &subscriptions)

        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == true }, "Never played")
        spinMainRunLoop(for: 0.5)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { session.snapshot?.isPlaying == false }, "Never paused")

        XCTAssertEqual(published.first?.isPlaying, true)
        XCTAssertEqual(published.last?.isPlaying, false)
        for (earlier, later) in zip(published, published.dropFirst()) {
            XCTAssertNotEqual(earlier, later, "A snapshot was published with nothing changed")
        }
    }

    /// The title follows a rename; a closed reader's changes reach nothing.
    func testTheSnapshotFollowsTheOpenReaderAlone() throws {
        let world = try makeIntegrationWorld("PhoneSnapshotRename")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)
        session.noteBookEngaged()

        reader.book.title = "Harbour Tide Tables"
        XCTAssertTrue(eventually { session.snapshot?.title == "Harbour Tide Tables" }, "The title never changed")

        session.closeReader()
        reader.book.title = "Renamed After Closing"
        spinMainRunLoop(for: 0.1)
        XCTAssertNil(session.snapshot)
    }

    /// The snapshot carries the reader's error alert, the Mac's, as it comes
    /// and as it goes, so the reader's screen can show it without observing
    /// the reader.
    func testTheSnapshotCarriesTheReadersErrorAlert() throws {
        let world = try makeIntegrationWorld("PhoneSnapshotError")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let session = makeSession(in: world)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { session.snapshot?.isLoading == false })
        XCTAssertNil(session.snapshot?.errorAlert)

        reader.errorMessage = "The audio file could not be played."
        XCTAssertTrue(eventually { session.snapshot?.errorAlert != nil }, "The error never reached the snapshot")
        XCTAssertEqual(session.snapshot?.errorAlert, reader.errorAlert)
        XCTAssertEqual(session.snapshot?.errorAlert?.message, "The audio file could not be played.")

        reader.errorMessage = nil
        XCTAssertTrue(eventually { session.snapshot?.errorAlert == nil }, "The error never went from the snapshot")
    }

    // MARK: - Reopening

    /// The book open is kept for the next launch, with whether its screen was
    /// showing, and a new session finds it there; closing keeps nothing.
    func testTheOpenBookIsKeptForTheNextLaunch() throws {
        let world = try makeIntegrationWorld("PhoneReopen")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneReopen")
        let session = makeSession(in: world, preferences: preferences)
        let reader = try XCTUnwrap(session.open(book))
        waitForReaderToLoad(reader)
        XCTAssertTrue(eventually { preferences.string(forKey: PhoneSession.openingBookKey) == nil }, "Still opening")
        session.noteAppLeavingForeground(readerScreenShowing: true)

        let nextLaunch = makeSession(in: world, preferences: preferences)
        guard case let .reopen(reopening) = nextLaunch.takeReopeningAtLaunch(fileOpened: false) else {
            return XCTFail("Nothing to reopen")
        }
        XCTAssertEqual(reopening.book.id, book.id)
        XCTAssertTrue(reopening.showsReaderScreen)
        XCTAssertFalse(reopening.readFromReadingList)

        session.closeReader()
        XCTAssertNil(nextLaunch.bookToReopenAtLaunch, "A closed book opens again")
    }

    /// A file opened at launch wins over reopening.
    func testAFileOpenedAtLaunchWinsOverReopening() throws {
        let world = try makeIntegrationWorld("PhoneReopenFile")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneReopenFile")
        preferences.set(book.id.uuidString, forKey: PhoneSession.reopenBookKey)
        let session = makeSession(in: world, preferences: preferences)

        XCTAssertEqual(session.takeReopeningAtLaunch(fileOpened: true), .nothing)
    }

    /// A book the app closed while opening is not opened again: the marks are
    /// cleared, and the sentence to say names it. Once its load ends, the mark
    /// goes by itself.
    func testABookThatClosedTheAppWhileOpeningIsNotReopened() throws {
        let world = try makeIntegrationWorld("PhoneOpeningCrash")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneOpeningCrash")
        let session = makeSession(in: world, preferences: preferences)

        let reader = try XCTUnwrap(session.open(book))
        XCTAssertEqual(preferences.string(forKey: PhoneSession.openingBookKey), book.id.uuidString, "Not marked first")
        waitForReaderToLoad(reader)
        XCTAssertTrue(
            eventually { preferences.string(forKey: PhoneSession.openingBookKey) == nil },
            "The mark outlived the load"
        )

        // As a launch finds it after the app ended during the load.
        preferences.set(book.id.uuidString, forKey: PhoneSession.openingBookKey)
        let nextLaunch = makeSession(in: world, preferences: preferences)
        XCTAssertNil(nextLaunch.bookToReopenAtLaunch)
        XCTAssertEqual(
            nextLaunch.takeReopeningAtLaunch(fileOpened: false),
            .closedWhileOpening("TextMouth closed while opening Tide Tables, so it wasn't reopened.")
        )
        XCTAssertNil(preferences.string(forKey: PhoneSession.openingBookKey))
        XCTAssertNil(preferences.string(forKey: PhoneSession.reopenBookKey))
    }

    /// The reopen keys go with the crash guard, as the session is made, not
    /// only when the first activation acts on the verdict: the guard is gone
    /// from disk at that moment, so an app that ends again before its first
    /// activation must find no keys naming the book it ended opening. The
    /// launch after that one reopens nothing and says nothing.
    func testTheReopenKeysGoWithTheCrashGuardWhenTheSessionIsMade() throws {
        let world = try makeIntegrationWorld("PhoneReopenKeysGuard")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneReopenKeysGuard")
        // As the run that ended while opening the book left the disk.
        preferences.set(book.id.uuidString, forKey: PhoneSession.openingBookKey)
        preferences.set(book.id.uuidString, forKey: PhoneSession.reopenBookKey)
        preferences.set(true, forKey: PhoneSession.reopenShowsReaderKey)
        preferences.set(true, forKey: PhoneSession.reopenFromReadingListKey)

        // This launch's session is made; the app ends before the first
        // activation, so `takeReopeningAtLaunch` never runs.
        let crashedLaunch = makeSession(in: world, preferences: preferences)
        let keys = [
            PhoneSession.openingBookKey, PhoneSession.reopenBookKey,
            PhoneSession.reopenShowsReaderKey, PhoneSession.reopenFromReadingListKey,
        ]
        let leftOnDisk = keys.filter { preferences.object(forKey: $0) != nil }
        XCTAssertEqual(leftOnDisk, [], "These keys outlived the crash guard's clearing: \(leftOnDisk)")

        // The next launch, made before the crashed launch ever takes its
        // verdict, as after a crash before activation: nothing to reopen.
        // (With the keys still on disk, it would reopen the book.)
        let nextLaunch = makeSession(in: world, preferences: preferences)
        XCTAssertNil(nextLaunch.bookToReopenAtLaunch, "The book that crashed the app reopens")
        XCTAssertEqual(nextLaunch.takeReopeningAtLaunch(fileOpened: false), .nothing)

        // The launch that decides still knows, from memory, to say so.
        XCTAssertNil(crashedLaunch.bookToReopenAtLaunch)
        XCTAssertEqual(
            crashedLaunch.takeReopeningAtLaunch(fileOpened: false),
            .closedWhileOpening("TextMouth closed while opening Tide Tables, so it wasn't reopened.")
        )
    }

    /// A book opened since the session was made, as a Play from the lock
    /// screen opens one before the first activation, keeps its reopen keys
    /// when the verdict on the crashed book is taken: the verdict says the
    /// crashed book wasn't reopened, and clears nothing of the open one's.
    /// (The keys of the crashed book were cleared as the session was made.)
    func testTheVerdictLeavesTheKeysOfABookOpenedSince() throws {
        let world = try makeIntegrationWorld("PhoneReopenKeysSince")
        let crashed = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let playing = try world.makeSilentAudioBook(title: "Salt Marsh", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneReopenKeysSince")
        // The last run ended while opening Tide Tables.
        preferences.set(crashed.id.uuidString, forKey: PhoneSession.openingBookKey)
        let session = makeSession(in: world, preferences: preferences)

        // A Play from the lock screen opens Salt Marsh before any activation.
        let reader = try XCTUnwrap(session.open(playing))
        waitForReaderToLoad(reader)
        XCTAssertEqual(preferences.string(forKey: PhoneSession.reopenBookKey), playing.id.uuidString, "Salt Marsh's keys were not written")

        // The first activation: a book is open, so no file or reopening wins,
        // and the verdict on the crashed book is taken.
        XCTAssertEqual(
            session.takeReopeningAtLaunch(fileOpened: true),
            .closedWhileOpening("TextMouth closed while opening Tide Tables, so it wasn't reopened.")
        )
        XCTAssertEqual(
            preferences.string(forKey: PhoneSession.reopenBookKey), playing.id.uuidString,
            "The verdict cleared the keys of the book opened since"
        )
    }

    /// With no crash guard, the session being made leaves the reopen keys for
    /// the first activation, which opens the book.
    func testTheReopenKeysStandWhenNoCrashGuardIsFound() throws {
        let world = try makeIntegrationWorld("PhoneReopenKeysStand")
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let preferences = makeSandboxedPreferences("PhoneReopenKeysStand")
        preferences.set(book.id.uuidString, forKey: PhoneSession.reopenBookKey)
        preferences.set(true, forKey: PhoneSession.reopenShowsReaderKey)

        let session = makeSession(in: world, preferences: preferences)

        XCTAssertEqual(preferences.string(forKey: PhoneSession.reopenBookKey), book.id.uuidString)
        XCTAssertEqual(session.bookToReopenAtLaunch?.id, book.id)
    }

    /// A book no longer in the library, or a damaged value, clears what is kept.
    func testABookGoneFromTheLibraryClearsWhatIsKept() throws {
        let world = try makeIntegrationWorld("PhoneReopenGone")
        let preferences = makeSandboxedPreferences("PhoneReopenGone")
        let session = makeSession(in: world, preferences: preferences)
        for value in [UUID().uuidString, "not an identifier"] {
            preferences.set(value, forKey: PhoneSession.reopenBookKey)
            XCTAssertEqual(session.takeReopeningAtLaunch(fileOpened: false), .nothing)
            XCTAssertNil(preferences.string(forKey: PhoneSession.reopenBookKey), value)
        }
    }

    /// With a book behind the one on screen, the book behind is kept, without
    /// its screen: the one on screen has not been played.
    func testTheBookBehindIsTheOneKept() throws {
        let pair = try makePlayingPair("PhoneReopenPair")

        pair.session.noteAppLeavingForeground(readerScreenShowing: true)

        XCTAssertEqual(pair.session.bookToReopenAtLaunch?.id, pair.firstBook.id)
        XCTAssertFalse(pair.preferences.bool(forKey: PhoneSession.reopenShowsReaderKey))
    }

    // MARK: - The Sleep Timer and the Other Book (B68)

    /// A sleep timer goes with the listening: the book on screen, played over
    /// the one behind, takes the timer with the time it has left, counting,
    /// whether the book behind was playing or paused, and nothing is said. Its
    /// screen shows the timer. As it runs out it pauses the book heard. The
    /// book behind once closed with the timer, without a word, and the other
    /// book played all night.
    func testASleepTimerGoesWithTheOtherBookAsItPlays() throws {
        preserveSleepTimers()
        for isPaused in [false, true] {
            let context = isPaused ? "from a paused book" : "from a playing book"
            let pair = try makePlayingPair("PhoneTimerPlay\(isPaused)")
            let timer = startTimer(in: pair.first)
            if isPaused { pair.first.pause(playingPauseSound: false) }

            let played = recordingAnnouncements {
                pair.session.togglePlayPause()
                XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed }, "\(context): the second never took over")
            }

            XCTAssertEqual(played.announcements.map(\.message), [], context)
            assertTimer(timer, isOf: pair.second, context)
            assertSleepTimerShows(on: pair.second, in: pair.session, context)
            let ranOut = recordingAnnouncements { timer._expireForTesting() }
            XCTAssertEqual(ranOut.announcements.map(\.message), [ReaderViewModel.sleepTimerExpiredAnnouncement], context)
            XCTAssertFalse(pair.second.isPlaybackUnderWay, "\(context): the book heard played on past the timer's end")
            pair.session.closeReader()
        }
    }

    /// The Sleep Timer stays under Play all the while its timer goes with the
    /// other book. Gone for an instant, it would send VoiceOver's focus from
    /// itself to Play. No reader of the first book is left to show it, and
    /// once the timer has run out it goes, its value Off.
    func testTheSleepTimerStaysOnTheScreenAsItGoesWithTheOtherBook() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerStays")
        let timer = startTimer(in: pair.first)
        // The screen's own watch on the timer, with VoiceOver on the control.
        var focusMoves: [PhoneControlKind] = []
        let watcher = PhoneSleepTimerWatcher(isFocusedOnTimer: { true }, requestFocus: { kind, _ in focusMoves.append(kind) })
        watcher.watch(pair.session.reader?.sleepTimerService)
        var shown: [Bool] = []
        watcher.$runs.sink { shown.append($0) }.store(in: &subscriptions)

        pair.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed }, "The second never took over")

        XCTAssertEqual(shown, [true], "The Sleep Timer left the screen on the way")
        XCTAssertEqual(focusMoves, [], "VoiceOver was sent off the Sleep Timer")
        XCTAssertNil(pair.session.listeningReader, "A reader of the first book is left")
        assertSleepTimerShows(on: pair.second, in: pair.session, "once the other book plays")

        timer._expireForTesting()
        XCTAssertFalse(watcher.runs, "The Sleep Timer stayed on the screen after its timer ran out")
        XCTAssertEqual(focusMoves, [.play])
        XCTAssertEqual(PhoneReaderModel(session: pair.session).description(of: .sleepTimer)?.value, "Off")
    }

    /// A book opened over the one that plays, and left without being played,
    /// leaves the timer as it was: the first book's, counting, while the
    /// other is on screen and once Back has closed it.
    func testABookOpenedAndNeverPlayedLeavesTheSleepTimerAsItWas() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerUnplayed")
        let timer = startTimer(in: pair.first)

        let opened = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
        waitForReaderToLoad(opened)
        assertTimer(timer, isOf: pair.first, "with another book opened over it")
        pair.session.leaveReader()

        XCTAssertTrue(opened.hasClosed)
        assertTimer(timer, isOf: pair.first, "once Back has left that book")
    }

    /// The first book, opened again once the other has taken the timer from
    /// it, takes it back as it plays, in a new reader, and not before.
    func testTheFirstBookOpenedAgainTakesTheSleepTimerBackAsItPlays() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerBack")
        let timer = startTimer(in: pair.first)
        pair.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed }, "The second never took over")

        let again = try XCTUnwrap(pair.session.open(pair.firstBook))
        waitForReaderToLoad(again)
        assertTimer(timer, isOf: pair.second, "before the first plays again")
        pair.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { pair.second.hasClosed }, "The first never took over again")

        assertTimer(timer, isOf: again, "once the first plays again")
    }

    /// A timer set in a book that gives way unplayed goes with the book
    /// behind, however it gives way: by Back, by the row of the book behind,
    /// by a third book's, or taken out of the library. Set there, the timer
    /// had replaced the one of the book behind, which would play on with none.
    func testASleepTimerSetInABookLeftUnplayedGoesWithTheBookBehind() throws {
        preserveSleepTimers()
        let ways: [(name: String, giveWay: (PlayingPair) throws -> Void)] = [
            ("Back", { $0.session.leaveReader() }),
            ("the row of the book behind", { $0.session.open($0.firstBook) }),
            ("a third book", { $0.session.open(try self.makeThirdBook(in: $0)) }),
            ("its removal", { $0.session.closeBook(id: $0.secondBook.id) }),
        ]
        for (index, way) in ways.enumerated() {
            let pair = try makePlayingPair("PhoneTimerGivesWay\(index)")
            let timer = startTimer(in: pair.second)

            let recorder = try recordingAnnouncements { try way.giveWay(pair) }

            XCTAssertTrue(pair.second.hasClosed, way.name)
            XCTAssertEqual(recorder.announcements.map(\.message), [], way.name)
            assertTimer(timer, isOf: pair.first, way.name)
            pair.session.closeReader()
        }
    }

    /// A timer left to a book that does not play stands still until it does:
    /// to a paused book behind, as Back leaves the unplayed one, and to the
    /// book on screen, as the one that played behind it leaves the library.
    func testASleepTimerLeftToABookThatDoesNotPlayWaitsForItsPlay() throws {
        preserveSleepTimers()
        for behindIsRemoved in [false, true] {
            let context = behindIsRemoved ? "left to the book on screen" : "left to the paused book behind"
            let pair = try makePlayingPair("PhoneTimerWaits\(behindIsRemoved)")
            let staying = behindIsRemoved ? pair.second : pair.first
            let timer = startTimer(in: behindIsRemoved ? pair.first : pair.second)
            if behindIsRemoved {
                pair.session.closeBook(id: pair.firstBook.id)
            } else {
                pair.first.pause(playingPauseSound: false)
                pair.session.leaveReader()
            }

            assertTimer(timer, isOf: staying, counting: false, context)
            pair.session.togglePlayPause()
            XCTAssertTrue(eventually(within: 30) { staying.isPlaybackActivelyAdvancing }, "\(context): it never played")
            assertTimer(timer, isOf: staying, "\(context), once it plays")
            pair.session.closeReader()
        }
    }

    /// A timer set in a book whose Play only says that it is finished goes on
    /// with the book heard behind it, and stands still with none behind. Left
    /// with the finished book, it paused only that one as it ran out, and the
    /// other played all night.
    func testATimerSetInAFinishedBookGoesOnWithTheBookHeard() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerFinished")
        // A place past the last chapter's end opens at the book's end, finished.
        let finished = try XCTUnwrap(pair.session.open(try pair.world.makeSilentAudioBook(
            title: "Harbour Soundings",
            trackDurations: [5],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 1_000)
        )))
        waitForReaderToLoad(finished)
        let model = PhoneReaderModel(session: pair.session)

        let timer = startTimer(in: finished)
        let recorder = recordingAnnouncements { model.playScreenBookUnlessUnderWay(ifItIs: finished) }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Finished: Harbour Soundings"])
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "The book heard stopped")
        assertTimer(timer, isOf: pair.first, "over the book heard")

        pair.session.closeBook(id: pair.firstBook.id)
        _ = startTimer(in: finished)
        model.playScreenBookUnlessUnderWay(ifItIs: finished)
        assertTimer(timer, isOf: finished, counting: false, "with no book heard")
    }

    /// A shake after the timer ended goes on with the book the timer paused,
    /// behind the one on the screen, which is loaded or still loads. That one
    /// once played in its place, or, still loading, kept the shake from doing
    /// anything.
    func testAShakeGoesOnWithTheBookTheTimerPaused() throws {
        preserveSleepTimers()
        for isLoading in [false, true] {
            let context = isLoading ? "over a book that loads" : "over a loaded book"
            loadQueue = nil
            let pair = try makePlayingPair("PhoneShake\(isLoading)")
            let loads = holdLoads()
            loadQueue = loads.queue
            var shown = pair.second
            if isLoading { shown = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair))) }
            let timer = startTimer(in: pair.first)
            timer._expireForTesting()
            XCTAssertTrue(eventually { !pair.first.isPlaybackActivelyAdvancing }, "\(context): the timer paused nothing")
            let model = PhoneReaderModel(session: pair.session)

            XCTAssertEqual(model.restartSleepTimerAfterShake(), "Timer restarted: 30 minutes.", context)
            let play = try XCTUnwrap(model.playAfterTimerWords())
            play()

            XCTAssertTrue(pair.first.isPlaybackUnderWay, "\(context): the book the timer paused does not play")
            XCTAssertTrue(timer.isActive, context)
            XCTAssertEqual(timer.ownerID, pair.first.readerID, "\(context): the timer is another book's")
            loads.letRead()
            waitForReaderToLoad(shown)
            XCTAssertTrue(pair.session.reader === shown, "\(context): the screen's book left the screen")
            XCTAssertFalse(shown.isPlaybackUnderWay, "\(context): the screen's book plays")
            pair.session.closeReader()
        }
    }

    /// A book that can't be opened leaves the timer with the book that plays
    /// on: one refused, as it has left the library, and one whose file is
    /// gone, though Play was pressed while it loaded.
    func testABookThatCannotBeOpenedLeavesTheSleepTimerAsItWas() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerFailure")
        let timer = startTimer(in: pair.first)
        let missing = Book(
            title: "Missing Volume",
            format: .txt,
            filePath: "/nonexistent/\(UUID().uuidString).txt",
            md5Hash: UUID().uuidString
        )

        let recorder = try recordingAnnouncements {
            XCTAssertNil(pair.session.open(missing), "A book not in the library opened")
            assertTimer(timer, isOf: pair.first, "with a book refused")

            pair.world.library.library.addBook(missing)
            let failed = try XCTUnwrap(pair.session.open(missing))
            pair.session.togglePlayPause()
            waitForReaderToLoad(failed)
            XCTAssertNotNil(failed.loadErrorMessage, "The book should have failed to load")
            XCTAssertTrue(eventually { !pair.session.playWhenLoaded }, "The press still waits")
            assertTimer(timer, isOf: pair.first, "with a book that failed to load")
            // Set in its sheet, which was open as the load failed (B148).
            _ = startTimer(in: failed)
            PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: failed)
            assertTimer(timer, isOf: pair.first, "set in the book that failed to load")
            pair.session.leaveReader()
        }

        assertTimer(timer, isOf: pair.first, "once Back has left that book")
        XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "The first stopped")
        XCTAssertFalse(recorder.announcements.map(\.message).contains(SleepTimerHandOverWording.noBook))
    }

    /// Another book played while the timer fades the first one out ends the
    /// timer, as Next in Folder does, and says so once: the listener did not
    /// ask to cancel it. A fade begun while the timer was held for the next
    /// book of the first one, which that book's pause leaves alone, ends too.
    func testAnotherBookPlayedDuringTheFadeEndsTheSleepTimerAndSaysSo() throws {
        preserveSleepTimers()
        for isHeld in [false, true] {
            let context = isHeld ? "a timer held for a next book" : "a timer of the first book's"
            let pair = try makePlayingPair("PhoneTimerFade\(isHeld)")
            pair.world.settings.sleepFadeOutDuration = 10
            let timer = startTimer(in: pair.first)
            if isHeld { XCTAssertTrue(timer.hold(forBook: UUID(), from: pair.first.readerID), context) }
            timer._expireForTesting()
            XCTAssertTrue(timer.isFadingOut, "\(context): no fade began")

            let recorder = recordingAnnouncements {
                pair.session.togglePlayPause()
                XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed }, "\(context): the second never took over")
            }

            XCTAssertEqual(recorder.announcements.map(\.message), [SleepTimerHandOverWording.fadeEndedByTheMove], context)
            XCTAssertFalse(timer.isActive, "\(context): the timer runs on")
            XCTAssertTrue(pair.second.isPlaybackActivelyAdvancing, "\(context): the second does not play")
            pair.session.closeReader()
        }
    }

    /// Remote Play used to pause the first reader before the second could
    /// see the fade. The pause ended the timer without the usual warning.
    func testRemotePlayDuringAnotherBooksFadeAnnouncesCancellationOnce() throws {
        preserveSleepTimers()
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let pair = try makePlayingPair("PhoneRemoteFade", nowPlaying: media)
        pair.world.settings.sleepFadeOutDuration = 10
        let timer = startTimer(in: pair.first)
        timer._expireForTesting()
        XCTAssertTrue(timer.isFadingOut)

        let recorder = recordingAnnouncements {
            XCTAssertEqual(media.dispatchNow(.play, isSuppressed: false), .success)
            XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed })
        }
        XCTAssertEqual(recorder.announcements.map(\.message), [SleepTimerHandOverWording.fadeEndedByTheMove])
        XCTAssertFalse(timer.isActive)
        XCTAssertTrue(pair.second.isPlaybackActivelyAdvancing)
    }

    /// A timer set in a book that still loads, over one that plays, starts
    /// that book once it has loaded, as the Sleep Timer sheet asks once its
    /// words are said: the first book plays on with the timer until then, and
    /// stops as the new one plays and takes it. With that play taken back, by
    /// a press of Play as the book loads, the first keeps the timer. The new
    /// book once never started, and the first played on past the timer's end
    /// (B148).
    func testATimerSetWhileABookLoadsStartsThatBookOnceItHasLoaded() throws {
        preserveSleepTimers()
        for isTakenBack in [false, true] {
            let context = isTakenBack ? "its play taken back" : "its play awaited"
            let pair = try makePlayingPair("PhoneTimerLoading\(isTakenBack)")
            let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
            let timer = startTimer(in: loading)

            PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: loading)
            if isTakenBack { pair.session.togglePlayPause() }

            XCTAssertTrue(loading.isLoading, "\(context): the load should still be under way")
            assertTimer(timer, isOf: pair.first, "\(context), while the book loads")
            XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "\(context): the first stopped before the book could play")
            waitForReaderToLoad(loading)
            XCTAssertEqual(eventually(within: isTakenBack ? 0.2 : 30) { pair.first.hasClosed }, !isTakenBack, context)
            let heard = isTakenBack ? pair.first : loading
            XCTAssertTrue(heard.isPlaybackActivelyAdvancing, "\(context): \(heard.book.title) does not play")
            assertTimer(timer, isOf: heard, "\(context), once the book has loaded")
            pair.session.closeReader()
        }
    }

    /// Reset Timer, picked on the Sleep Timer control while the book on screen
    /// loads over one that plays, starts that book too once it has loaded, and
    /// the first plays on with the timer reset until then. It once did
    /// nothing, without a word (B148).
    func testResetTimerWhileABookLoadsStartsThatBookOnceItHasLoaded() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerResetLoading")
        let timer = startTimer(in: pair.first)
        let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))

        PhoneReaderModel(session: pair.session).perform(.resetSleepTimer)

        XCTAssertTrue(loading.isLoading, "The load should still be under way")
        XCTAssertEqual(timer.remainingSeconds, 30 * 60, "The timer was not reset")
        XCTAssertEqual(timer.ownerID, pair.first.readerID, "The book heard until then has lost the timer")
        XCTAssertTrue(eventually(within: 30) { pair.first.hasClosed }, "The book never took over")
        XCTAssertTrue(loading.isPlaybackActivelyAdvancing, "The book does not play")
        XCTAssertEqual(timer.ownerID, loading.readerID, "The book heard has no timer")
    }

    /// A timer set in a book just before the book asks for its password plays
    /// it once it is unlocked, as on the Mac; until then the timer counts for
    /// the book heard behind it. Back from the password panel gives up on the
    /// book, and on the play, and returns to the one heard. The play once
    /// ended as the panel came up.
    func testATimersPlayWaitsForTheBooksPassword() throws {
        preserveSleepTimers()
        for isLeft in [false, true] {
            let context = isLeft ? "Back from the panel" : "unlocked"
            loadQueue = nil
            let pair = try makePlayingPair("PhoneTimerLocked\(isLeft)")
            let loads = holdLoads()
            loadQueue = loads.queue
            let locked = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
            let timer = startTimer(in: locked)
            PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: locked)

            // As `beginUnlocking()` puts the panel up: the load ends there.
            locked.unlockPrompt = UnlockPromptState()
            locked.isLoading = false
            waitForMainQueueTurn()
            XCTAssertTrue(pair.session.playWhenLoaded, "\(context): the play did not wait for the password")
            assertTimer(timer, isOf: pair.first, "\(context), with the panel up")

            if isLeft {
                pair.session.leaveReader()
                XCTAssertTrue(locked.hasClosed, "\(context): the locked book stayed")
                XCTAssertTrue(pair.session.reader === pair.first, "\(context): the book heard did not come back")
            } else {
                // As the right password leaves it: the book loads.
                locked.unlockPrompt = nil
                locked.isLoading = true
            }
            loads.letRead()

            let heard = isLeft ? pair.first : locked
            XCTAssertEqual(eventually(within: isLeft ? 0.2 : 30) { pair.first.hasClosed }, !isLeft, context)
            XCTAssertTrue(heard.isPlaybackActivelyAdvancing, "\(context): \(heard.book.title) does not play")
            assertTimer(timer, isOf: heard, context)
            pair.session.closeReader()
        }
    }

    /// Back from the password panel of the only book open gives up on the play
    /// that waited for it: unlocked later, the book opens and is silent.
    func testBackFromThePasswordPanelOfTheOnlyBookGivesUpItsPlay() throws {
        let world = try makeIntegrationWorld("PhoneLockedAlone")
        let loads = holdLoads()
        loadQueue = loads.queue
        let session = makeSession(in: world)
        let locked = try XCTUnwrap(session.open(try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])))
        session.togglePlayPause()
        locked.unlockPrompt = UnlockPromptState()
        locked.isLoading = false
        waitForMainQueueTurn()
        XCTAssertTrue(session.playWhenLoaded, "The press did not wait for the password")

        session.leaveReader()

        XCTAssertFalse(session.playWhenLoaded, "The press outlived the panel")
        locked.unlockPrompt = nil
        locked.isLoading = true
        loads.letRead()
        waitForReaderToLoad(locked)
        XCTAssertFalse(eventually(within: 0.2) { locked.isPlaybackUnderWay }, "The book played by itself")
    }

    /// With no other book open, a timer set in a book that loads stands still
    /// until that book plays, as on the Mac: a load can take longer.
    func testATimerSetWhileTheOnlyBookLoadsStandsStillUntilItPlays() throws {
        preserveSleepTimers()
        let world = try makeIntegrationWorld("PhoneTimerAlone")
        let session = makeSession(in: world)
        let loading = try XCTUnwrap(session.open(try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])))
        let timer = startTimer(in: loading)

        PhoneReaderModel(session: session).playScreenBookUnlessUnderWay(ifItIs: loading)

        XCTAssertTrue(loading.isLoading, "The load should still be under way")
        assertTimer(timer, isOf: loading, counting: false, "while the book loads")
        waitForReaderToLoad(loading)
        XCTAssertTrue(eventually(within: 30) { loading.isPlaybackActivelyAdvancing }, "The book never played")
        assertTimer(timer, isOf: loading, "once it plays")
    }

    /// A late announcement must not become a fresh press of Play while the
    /// book loads. Nor may the next timer revive a Play already waiting for
    /// the first one (B414).
    func testOnlyTheCurrentTimersAnnouncementCanAskToPlayAfterLoading() throws {
        preserveSleepTimers()
        let world = try makeIntegrationWorld("PhoneTimerFarewell")
        let loads = holdLoads()
        loadQueue = loads.queue
        let session = makeSession(in: world)
        let book = try world.makeSilentAudioBook(title: "Train times", trackDurations: [5])
        let loading = try XCTUnwrap(session.open(book))
        let model = PhoneReaderModel(session: session)

        // Keep the sheet's action until its own announcement finishes.
        func setTimer() -> @MainActor () -> Void {
            _ = startTimer(in: loading)
            return PhoneReaderModel.actionForCurrentTimer(in: loading) {
                model.playScreenBookUnlessUnderWay(ifItIs: loading)
            }
        }

        let cancelled = setTimer()
        loading.cancelSleepTimer()
        cancelled()
        XCTAssertFalse(session.playWhenLoaded, "Cancellation turned the timer's Play into the listener's")
        let replaced = setTimer()
        let current = setTimer()
        replaced()
        XCTAssertFalse(session.playWhenLoaded, "The earlier timer started its replacement too soon")
        current()
        XCTAssertTrue(session.playWhenLoaded)
        loading.cancelSleepTimer()
        XCTAssertFalse(session.playWhenLoaded)
        let next = setTimer()
        XCTAssertFalse(session.playWhenLoaded, "A new timer revived the previous timer's Play")

        session.togglePlayPause()
        loading.cancelSleepTimer()
        next()
        XCTAssertTrue(session.playWhenLoaded, "The listener's own press was lost")
        session.togglePlayPause()
        XCTAssertFalse(session.playWhenLoaded)
        loads.letRead()
        waitForReaderToLoad(loading)
        XCTAssertFalse(loading.isPlaybackUnderWay)
    }

    /// A timer cancelled while the book it is to play still loads takes that
    /// play back, as on the Mac, and the first book plays on. A press of Play
    /// made before the timer was set is the listener's own, and is kept.
    func testCancellingTheTimerWhileABookLoadsTakesBackOnlyItsOwnPlay() throws {
        preserveSleepTimers()
        for isTheTimers in [true, false] {
            let context = isTheTimers ? "the timer's play" : "the listener's press"
            let pair = try makePlayingPair("PhoneTimerCancelled\(isTheTimers)")
            let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
            if !isTheTimers { pair.session.togglePlayPause() }
            _ = startTimer(in: loading)
            PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: loading)

            loading.cancelSleepTimer()

            XCTAssertTrue(loading.isLoading, "\(context): the load should still be under way")
            XCTAssertEqual(pair.session.playWhenLoaded, !isTheTimers, context)
            waitForReaderToLoad(loading)
            XCTAssertEqual(eventually(within: isTheTimers ? 0.2 : 30) { pair.first.hasClosed }, !isTheTimers, context)
            let heard = isTheTimers ? pair.first : loading
            XCTAssertTrue(heard.isPlaybackActivelyAdvancing, "\(context): \(heard.book.title) does not play")
            pair.session.closeReader()
        }
    }

    /// A sleep timer set after a press of Play that still waits for its book
    /// makes the press anew, and leaves it the listener's own. Made as an
    /// earlier timer faded out, by a listener awake, the press once played the
    /// book though the new timer had run out since; made long ago, it lapsed
    /// before its time.
    func testATimerSetAfterAPressThatWaitsMakesThePressAnew() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerAfterPress")
        let timer = startTimer(in: pair.first)
        // Longer than any test runs.
        timer.fadeOutDuration = 600
        var loads = holdLoads()
        loadQueue = loads.queue
        let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))
        timer._expireForTesting()
        XCTAssertTrue(timer.isFadingOut, "No fade began")
        pair.session.togglePlayPause()
        _ = startTimer(in: loading)
        PhoneReaderModel(session: pair.session).playScreenBookUnlessUnderWay(ifItIs: loading)
        XCTAssertTrue(pair.session.playWhenLoaded, "The press was lost")
        timer._expireForTesting()
        XCTAssertFalse(pair.session.playWhenLoaded, "The press outlived the timer set after it")
        loads.letRead()
        waitForReaderToLoad(loading)
        XCTAssertFalse(eventually(within: 0.2) { loading.isPlaybackUnderWay }, "The book plays with no timer")

        var now = Date()
        loads = holdLoads()
        loadQueue = loads.queue
        let session = makeSession(in: pair.world, requests: ReaderAutoplayRequests(now: { now }))
        let slow = try XCTUnwrap(session.open(try makeThirdBook(in: pair)))
        session.togglePlayPause()
        now += 1200
        _ = startTimer(in: slow)
        PhoneReaderModel(session: session).playScreenBookUnlessUnderWay(ifItIs: slow)
        now += 1200
        XCTAssertTrue(session.playWhenLoaded, "The press lapsed 20 minutes after it, not after the timer")
        slow.cancelSleepTimer()
        XCTAssertTrue(session.playWhenLoaded, "The press went with the timer")
    }

    /// A timer that runs out, or begins to fade out, while the book pressed to
    /// play still loads has ended listening, as before the next book of a move
    /// starts: once loaded, the book doesn't play to a listener asleep. A
    /// listener who presses Play during the fade is awake, and it plays, even
    /// when the fade is over before the book has loaded.
    func testATimerThatEndsWhileABookLoadsKeepsThatBookFromPlaying() throws {
        preserveSleepTimers()
        // Longer than any test runs.
        let endless: TimeInterval = 600
        let ways: [(name: String, fade: TimeInterval, isPressedLast: Bool, said: String?)] = [
            ("run out since the press", 0, false, ReaderViewModel.sleepTimerExpiredAnnouncement),
            ("fading out since the press", endless, false, nil),
            ("fading out before the press", endless, true, SleepTimerHandOverWording.fadeEndedByTheMove),
            ("faded out by the load's end", 0.1, true, ReaderViewModel.sleepTimerExpiredAnnouncement),
        ]
        for (index, way) in ways.enumerated() {
            loadQueue = nil
            let pair = try makePlayingPair("PhoneTimerEndsLoading\(index)")
            let timer = startTimer(in: pair.first)
            timer.fadeOutDuration = way.fade
            let loads = holdLoads()
            loadQueue = loads.queue
            let loading = try XCTUnwrap(pair.session.open(try makeThirdBook(in: pair)))

            let recorder = recordingAnnouncements {
                if way.isPressedLast { timer._expireForTesting() }
                pair.session.togglePlayPause()
                if !way.isPressedLast { timer._expireForTesting() }
                if way.fade < endless { XCTAssertTrue(eventually { !timer.isActive }, "\(way.name): the timer never ran out") }
                XCTAssertTrue(loading.isLoading, "\(way.name): the load was not held")
                XCTAssertEqual(pair.session.playWhenLoaded, way.isPressedLast, way.name)
                loads.letRead()
                waitForReaderToLoad(loading)
                XCTAssertEqual(
                    eventually(within: way.isPressedLast ? 30 : 0.2) { loading.isPlaybackUnderWay }, way.isPressedLast, way.name
                )
            }

            XCTAssertEqual(recorder.announcements.map(\.message), way.said.map { [$0] } ?? [], way.name)
            pair.session.closeReader()
        }
    }

    /// After iOS has reset its media services the book heard is opened again,
    /// paused, and its timer goes on with the new reader: it stands still, and
    /// counts again as the book plays. It once ended without a word (B148).
    func testASleepTimerGoesOnWithTheBookReopenedAfterAReset() throws {
        preserveSleepTimers()
        let pair = try makePlayingPair("PhoneTimerReset")
        let timer = startTimer(in: pair.first)

        let again = try XCTUnwrap(pair.session.reopenBookHeard())
        waitForReaderToLoad(again)

        XCTAssertTrue(pair.first.hasClosed)
        assertTimer(timer, isOf: again, counting: false, "once the book is open again")
        pair.session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { again.isPlaybackActivelyAdvancing }, "The book never played again")
        assertTimer(timer, isOf: again, "once it plays again")
    }

    // MARK: - What an Import Has to Tell (FU52)

    /// What an import has to tell while a book plays is said once the book
    /// has stopped, paused or closed, and not over it.
    func testWhatAnImportHasToTellIsSaidOnceTheBookHasStopped() throws {
        let ways: [(name: String, stop: (PlayingPair) -> Void)] = [
            ("paused", { $0.first.pause(playingPauseSound: false) }),
            ("closed", { $0.session.closeBook(id: $0.firstBook.id) }),
        ]
        for way in ways {
            let pair = try makePlayingPair("PhoneImportWords\(way.name)")
            let session = pair.session
            pair.world.library.importResults = AnnouncementResults(
                reports: { false }, playing: { [weak session] in session?.isAnyBookPlaying == true }
            )
            pair.world.library.closesBriefly(in: self)

            let recorder = recordingAnnouncements {
                pair.world.library.tellOfImport("One is in.")
                waitForWordsAfterAnswers(in: pair.world.library)
                XCTAssertTrue(pair.first.isPlaybackActivelyAdvancing, "\(way.name): the book stopped by itself")
                VoiceOverAnnouncer.announce("The book stops.")
                way.stop(pair)
                waitForMainQueueTurn()
                waitForWordsAfterAnswers(in: pair.world.library)
            }

            XCTAssertEqual(recorder.announcements.map(\.message), ["The book stops.", "One is in."], way.name)
            session.closeReader()
        }
    }

    /// What an import has to tell waits out Where Am I? too, which shows a text
    /// book paused while it speaks, and plays it on: it was heard over the
    /// summary and the book. A pause that ends both brings it.
    func testWhatAnImportHasToTellWaitsOutWhereAmI() throws {
        let pair = try makePlayingPair("PhoneImportWordsWhereAmI")
        let session = pair.session
        pair.world.library.importResults = AnnouncementResults(
            reports: { false }, playing: { [weak session] in session?.isAnyBookPlaying == true }
        )
        pair.world.library.closesBriefly(in: self)

        let recorder = recordingAnnouncements {
            pair.world.library.tellOfImport("One is in.")
            // As Where Am I? leaves a text book while it speaks.
            pair.first.wasPlayingBeforeWhereAmI = true
            pair.first.isWhereAmISpeaking = true
            pair.first.isCurrentlyPaused = true
            XCTAssertTrue(eventually { session.listeningSnapshot?.isPlaying == false }, "The book shows playing")
            waitForWordsAfterAnswers(in: pair.world.library)
            VoiceOverAnnouncer.announce("The summary stops.")
            pair.first.pause(playingPauseSound: false)
            waitForMainQueueTurn()
            waitForWordsAfterAnswers(in: pair.world.library)
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["The summary stops.", "One is in."])
        session.closeReader()
    }

    // MARK: - The Model of Its Readers

    /// A session has one model for its readers, which goes with it. Kept by
    /// the session's address, it outlived the session and answered for the
    /// next one made there, whose book it didn't know: now and then a test of
    /// the iPhone's keys heard nothing.
    func testTheReadersModelGoesWithItsSession() throws {
        let world = try makeIntegrationWorld("PhoneReadersModel")
        weak var model: PhoneReaderModel?
        autoreleasepool {
            let session = PhoneSession(
                library: world.library, settings: world.settings, soundEffects: makeSounds(),
                notificationCenter: world.notifications, preferences: makeSandboxedPreferences("PhoneReadersModel"),
                makeReader: { world.openReader(for: $0) }
            )
            model = PhoneReaderModel.attached(to: session)
            XCTAssertNotNil(model)
            XCTAssertTrue(model === PhoneReaderModel.attached(to: session), "Two screens of one session have two models")
        }
        XCTAssertTrue(eventually(within: 5) { model == nil }, "The model outlived its session")
    }

    // MARK: - Support

    /// The seconds left on a timer `startTimer(in:)` starts.
    private static let secondsLeft = 1000

    /// Starts a timer of 30 minutes in `reader`, `secondsLeft` to go, so a
    /// timer started afresh would not pass for this one, and returns the
    /// timer, which the session's readers share.
    private func startTimer(in reader: ReaderViewModel) -> SleepTimerService {
        reader.startSleepTimer(duration: .minutes(30))
        reader.sleepTimerService.remainingSeconds = Self.secondsLeft
        return reader.sleepTimerService
    }

    /// Checks that `timer`, started by `startTimer(in:)`, runs as `reader`'s,
    /// with the time it had left, less what the test has played since, and
    /// that it counts, or stands still where `counting` is false.
    private func assertTimer(
        _ timer: SleepTimerService,
        isOf reader: ReaderViewModel,
        counting: Bool = true,
        _ context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(timer.isActive, "\(context): the timer ended", file: file, line: line)
        XCTAssertEqual(timer.ownerID, reader.readerID, "\(context): not the timer of \(reader.book.title)", file: file, line: line)
        XCTAssertEqual(timer.duration, .minutes(30), context, file: file, line: line)
        let left = timer.remainingSeconds
        XCTAssertTrue(
            left <= Self.secondsLeft && left > Self.secondsLeft - 120,
            "\(context): \(left) seconds left, from \(Self.secondsLeft)",
            file: file,
            line: line
        )
        timer._advanceCountdownForTesting()
        XCTAssertEqual(
            timer.remainingSeconds, counting ? left - 1 : left,
            "\(context): the timer \(counting ? "stands still" : "counts")",
            file: file,
            line: line
        )
    }

    /// A third book in `pair`'s world.
    private func makeThirdBook(in pair: PlayingPair) throws -> Book {
        try pair.world.makeSilentAudioBook(title: "Third Volume", trackDurations: [5])
    }

    /// A world with one book playing and a second opened over it, loaded.
    private struct PlayingPair {
        let world: IntegrationWorld
        let session: PhoneSession
        let preferences: UserDefaults
        let firstBook: Book
        let secondBook: Book
        let first: ReaderViewModel
        let second: ReaderViewModel
    }

    /// Makes a `PlayingPair`, failing the test when the first never plays.
    private func makePlayingPair(_ label: String, nowPlaying: NowPlayingService? = nil) throws -> PlayingPair {
        let world = try makeIntegrationWorld(label)
        let firstBook = try world.makeSilentAudioBook(title: "Playing Volume", trackDurations: [30])
        let secondBook = try world.makeSilentAudioBook(title: "Looked-At Volume", trackDurations: [30])
        let preferences = makeSandboxedPreferences(label)
        let session = makeSession(in: world, preferences: preferences, nowPlaying: nowPlaying)
        let first = try XCTUnwrap(session.open(firstBook))
        waitForReaderToLoad(first)
        session.togglePlayPause()
        XCTAssertTrue(eventually(within: 30) { first.isPlaybackActivelyAdvancing }, "The first never played")
        let second = try XCTUnwrap(session.open(secondBook))
        waitForReaderToLoad(second)
        XCTAssertTrue(eventually { preferences.string(forKey: PhoneSession.openingBookKey) == nil }, "Still opening")
        return PlayingPair(
            world: world,
            session: session,
            preferences: preferences,
            firstBook: firstBook,
            secondBook: secondBook,
            first: first,
            second: second
        )
    }

    /// A sound service whose sounds reach a player that records them and plays
    /// nothing aloud.
    private func makeSounds() -> SoundEffectService {
        SoundEffectService(
            preferences: makeSandboxedPreferences("Sounds"),
            player: HeldSoundEffectPlayer(holding: false)
        )
    }

    /// A session over `world`, whose readers the world makes, over its own
    /// notification center and a media session of the test's own, which shows
    /// nothing to the system. Its readers close when the test ends, before the
    /// world is taken apart: tear-down blocks run last registered first.
    private func makeSession(
        in world: IntegrationWorld,
        sounds: SoundEffectService? = nil,
        preferences: UserDefaults? = nil,
        nowPlaying: NowPlayingService? = nil,
        requests: ReaderAutoplayRequests? = nil
    ) -> PhoneSession {
        let media = nowPlaying ?? NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        // The phone shows one reader at a time, and its readers share one
        // sleep timer, as `SleepTimerService.shared` is on an iPhone.
        let phoneTimer = SleepTimerService()
        let session = PhoneSession(
            library: world.library,
            settings: world.settings,
            soundEffects: sounds ?? makeSounds(),
            notificationCenter: world.notifications,
            autoplayRequests: requests ?? world.autoplayRequests,
            preferences: preferences ?? makeSandboxedPreferences("Session"),
            makeReader: { [weak self] book in
                world.openReader(for: book, nowPlaying: media, loadQueue: self?.loadQueue, sleepTimer: phoneTimer)
            }
        )
        addTeardownBlock { session.closeReader() }
        return session
    }

    /// Puts the app's last opened book back when the test ends: every reader
    /// made in a test records itself there.
    private func preserveLastOpenedBook() {
        let config = ConfigService.shared
        let saved = config.config.lastOpenedBookID
        addTeardownBlock { config.config.lastOpenedBookID = saved }
    }

    /// Records each request to show the reader's screen, and returns them when
    /// called.
    private func recordScreenRequests(of session: PhoneSession) -> () -> [UUID] {
        var requested: [UUID] = []
        session.showReaderRequests.sink { requested.append($0) }.store(in: &subscriptions)
        return { requested }
    }

    /// Three books in one folder of a world that goes on to the next book at
    /// each one's end.
    private struct FolderWorld {
        let world: IntegrationWorld
        let first: Book
        let second: Book
        let third: Book
    }

    /// Makes a `FolderWorld`. The titles order the books in their folder, and
    /// the tracks are longer than any test runs.
    private func makeFolderWorld(_ label: String) throws -> FolderWorld {
        let world = try makeIntegrationWorld(label)
        let book: (String) throws -> Book = { title in
            try world.makeSilentAudioBook(title: title, trackDurations: [5, 5], endOfBook: .continueNext)
        }
        let first = try book("A Volume")
        let second = try book("B Volume")
        let third = try book("C Volume")
        world.library.library.folders = [BookFolder(name: world.folder.path)]
        world.settings.endOfBookBehavior = .continueNext
        return FolderWorld(world: world, first: first, second: second, third: third)
    }
}
