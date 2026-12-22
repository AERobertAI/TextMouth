import XCTest
@testable import TextMouth

/// Reopening at launch (`PhoneLifeCycle+Reopening`): what the next launch does
/// with the book open when the app last ended, over a model of private parts,
/// whose readers are real readers of silent audiobooks in a private world.
@MainActor
final class PhoneLifeCycleReopeningTests: XCTestCase {
    /// A book whose reader's screen was showing opens again, paused at its
    /// place, with its screen pushed over the Library; the screen says the title, not the launch.
    func testAReaderOnScreenIsOpenedAgainWithItsScreen() throws {
        let parts = try makeParts("PhoneReopenReader")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        keep(book, showingItsScreen: true, in: parts)
        let model = makeModel(parts)
        var isKnown = false
        model.session.whenReopeningIsKnown { isKnown = true }
        XCTAssertTrue(isKnown, "a book of no feed waited for the feeds' records")

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, PhoneLifeCycle.LaunchReopened(showsReader: true, lowPriorityWords: nil), "The reader's arrival says the title")
        XCTAssertEqual(model.session.reader?.book.id, book.id)
        XCTAssertEqual(model.path, [.reader])
        let reader = try XCTUnwrap(model.session.reader)
        waitForReaderToLoad(reader)
        XCTAssertFalse(reader.isPlaybackActivelyAdvancing, "Reopened playing")
    }

    /// While the index recovery sheet asks what to do, or says what it did (B98), the book opens but its reader's screen
    /// waits, so that its arrival puts VoiceOver on Play, and says the title, once the sheet has closed. The Library then
    /// takes no focus, as it does when the sheet closes with no reader waiting, or a reader that has closed meanwhile.
    func testTheReadersScreenWaitsForTheIndexRecoverySheet() throws {
        let parts = try makeParts("PhoneReopenRecovery")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        keep(book, showingItsScreen: true, in: parts)
        let model = makeModel(parts)
        var libraryFocuses = 0
        let closings = model.indexRecoveryClosed.sink { libraryFocuses += 1 }
        defer { closings.cancel() }
        model.library.showIndexRecoveryOptions = true

        XCTAssertTrue(model.lifeCycle.reopenAtLaunch(in: model).showsReader)
        XCTAssertEqual(model.session.reader?.book.id, book.id)
        XCTAssertEqual(model.path, [], "the reader's screen arrived under the sheet")

        model.library.showIndexRecoveryOptions = false
        model.indexRecoverySheetClosed()
        XCTAssertEqual(model.path, [.reader])
        XCTAssertEqual(libraryFocuses, 0)

        model.path = []
        model.indexRecoverySheetClosed()
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(libraryFocuses, 1)

        XCTAssertNotNil(model.session.open(book))
        model.library.showIndexRecoveryOptions = true
        model.showReader()
        model.session.closeReader()
        model.library.showIndexRecoveryOptions = false
        model.indexRecoverySheetClosed()
        XCTAssertEqual(model.path, [], "a reader's screen with no book")
        XCTAssertEqual(libraryFocuses, 2)

        model.indexRecoverySheet = PhoneIndexRecovery(result: .restored(bookCount: 1))
        XCTAssertNotNil(model.session.open(book))
        model.showReader()
        XCTAssertEqual(model.path, [], "the reader's screen arrived under the result")
        model.indexRecoverySheet.dismiss(in: model.library)
        model.indexRecoverySheetClosed()
        XCTAssertEqual(model.path, [.reader])
    }

    /// A book left with the Library showing is not opened: the Library opens,
    /// with nothing said, and the book waits in its Continue row.
    func testABookLeftWithTheLibraryShowingIsNotOpened() throws {
        let parts = try makeParts("PhoneReopenLibrary")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        keep(book, showingItsScreen: false, in: parts)
        let model = makeModel(parts)

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, .nothing)
        XCTAssertNil(model.session.reader)
        XCTAssertEqual(model.path, [])
    }

    /// A book that was to leave the Reading List once its reader closed, when
    /// iOS ended the app instead, still leaves it (B216): at the launch when
    /// the Library was showing, and otherwise as the reader opened again is
    /// left. Play then goes on with the list's next book. One the listener had
    /// gone back over stays on the list.
    func testABookThatEndedBeforeTheLaunchLeavesTheReadingList() throws {
        for (showsItsScreen, restsAtItsEnd) in [(false, true), (true, true), (false, false), (true, false)] {
            let why = "its screen showing: \(showsItsScreen), at its end: \(restsAtItsEnd)"
            var made: [Book] = []
            let parts = try makeParts("PhoneReopenEnded\(showsItsScreen)\(restsAtItsEnd)") { world, preferences in
                made = try ["Tide Tables", "Harbor Lights"].map { try world.makeSilentAudioBook(title: $0, trackDurations: [5]) }
                let ended = try XCTUnwrap(made.first)
                let length = try BookContentAnalysisService.load(book: ended).index.totalCharacterCount
                world.library.updateBook(id: ended.id) {
                    $0.totalCharacterCount = length
                    $0.readingPosition = ReadingPosition(characterOffset: restsAtItsEnd ? length : 0)
                }
                world.library.library.readingList = ReadingList(bookIDs: made.map(\.id), removesFinished: true)
                Self.keep(ended, showingItsScreen: showsItsScreen, in: preferences)
                preferences.set(true, forKey: PhoneSession.reopenFromReadingListKey)
                preferences.set([ended.id.uuidString], forKey: PhoneSession.finishedInReadingListKey)
            }
            let (ended, next) = (try XCTUnwrap(made.first), try XCTUnwrap(made.last))
            let list = { parts.world.library.readingList }
            let model = makeModel(parts)

            XCTAssertEqual(model.lifeCycle.reopenAtLaunch(in: model).showsReader, showsItsScreen, why)

            if showsItsScreen {
                XCTAssertTrue(list().contains(ended.id), "the book left the list under its reader; \(why)")
                waitForReaderToLoad(try XCTUnwrap(model.session.reader))
                model.path = []
            }
            XCTAssertNil(model.session.reader, why)
            XCTAssertEqual(list().contains(ended.id), !restsAtItsEnd, why)
            guard restsAtItsEnd else { continue }
            XCTAssertTrue(model.session.togglePlayPauseFromAnywhere(), why)
            XCTAssertEqual(model.session.reader?.book.id, next.id, why)
            XCTAssertEqual(model.session.reader?.isOpenedFromReadingList, true, why)
        }
    }

    /// After the app ended while opening a book, the book is not opened, and
    /// the crash guard's sentence is what is said.
    func testABookThatClosedTheAppWhileOpeningIsNotOpenedAndIsNamed() throws {
        // The last run's mark is on disk before this run's session is made.
        // The keys the run kept as it ended are on disk beside the mark.
        var opening: Book?
        let parts = try makeParts("PhoneReopenCrash") { world, preferences in
            let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
            preferences.set(book.id.uuidString, forKey: PhoneSession.openingBookKey)
            Self.keep(book, showingItsScreen: true, in: preferences)
            opening = book
        }
        XCTAssertNotNil(opening)
        let model = makeModel(parts)

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, PhoneLifeCycle.LaunchReopened(
            showsReader: false,
            lowPriorityWords: "TextMouth closed while opening Tide Tables, so it wasn't reopened."
        ))
        XCTAssertNil(model.session.reader)
        XCTAssertEqual(model.path, [])
        // And nothing is left that would reopen the book at the next launch.
        XCTAssertNil(parts.preferences.string(forKey: PhoneSession.reopenBookKey), "The crashed book's key outlived the verdict")
    }

    /// A file opened at launch wins over reopening: nothing is opened, and
    /// nothing said.
    func testAFileOpenedAtLaunchWinsOverReopening() throws {
        let parts = try makeParts("PhoneReopenFile")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        keep(book, showingItsScreen: true, in: parts)
        let model = makeModel(parts)
        model.lifeCycle.openedFiles = { _ in }
        model.lifeCycle.sceneOpened([URL(fileURLWithPath: "/nonexistent/Arrived.epub")])

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, .nothing)
        XCTAssertNil(model.session.reader)
        XCTAssertEqual(model.path, [])
    }

    /// A reader already open, as when a Play from the lock screen woke the app,
    /// is left as it is: nothing is opened over it, and the screen stays.
    func testAReaderAlreadyOpenIsLeftAsItIs() throws {
        let parts = try makeParts("PhoneReopenOpen")
        let kept = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let playing = try parts.world.makeSilentAudioBook(title: "Ferry Notes", trackDurations: [5])
        keep(kept, showingItsScreen: true, in: parts)
        let model = makeModel(parts)
        let reader = try XCTUnwrap(model.session.open(playing))

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, .nothing)
        XCTAssertTrue(model.session.reader === reader)
        XCTAssertEqual(model.path, [])
    }

    /// A listener who went to another screen while the launch waited for the feeds' records (B206) stays there: the book is
    /// not opened over it, and is kept for the next launch.
    func testABookIsNotOpenedOverAnotherScreen() throws {
        let parts = try makeParts("PhoneReopenElsewhere")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        keep(book, showingItsScreen: true, in: parts)
        let model = makeModel(parts)
        model.path = [.folder(path: "Field Notes")]

        let reopened = model.lifeCycle.reopenAtLaunch(in: model)

        XCTAssertEqual(reopened, .nothing)
        XCTAssertNil(model.session.reader)
        XCTAssertEqual(model.path, [.folder(path: "Field Notes")])
        XCTAssertEqual(model.session.bookToReopenAtLaunch?.id, book.id)
    }

    /// The reader no longer posts on a pair of fixed deadlines. The crash guard keeps its own wait.
    func testCrashGuardKeepsItsSpeechDelay() {
        XCTAssertEqual(PhoneLifeCycle.wordsDelay, 0.6)
    }

    // MARK: - Helpers

    /// What a model is made over.
    private struct Parts {
        let world: IntegrationWorld
        let session: PhoneSession
        let sounds: SoundEffectService
        let preferences: UserDefaults
        let config: ConfigService
    }

    /// Keeps `book` for the next launch in `parts`' preferences, as a session
    /// leaves them when the app leaves the screen.
    private func keep(_ book: Book, showingItsScreen: Bool, in parts: Parts) {
        Self.keep(book, showingItsScreen: showingItsScreen, in: parts.preferences)
    }

    /// The same, into any preferences: for keys that must be on disk before
    /// the session is made.
    private static func keep(_ book: Book, showingItsScreen: Bool, in preferences: UserDefaults) {
        preferences.set(book.id.uuidString, forKey: PhoneSession.reopenBookKey)
        preferences.set(showingItsScreen, forKey: PhoneSession.reopenShowsReaderKey)
        preferences.set(false, forKey: PhoneSession.reopenFromReadingListKey)
    }

    /// Private parts for a model, whose readers close as the test ends.
    /// `beforeTheSession` runs on the world and the preferences before the
    /// session is made, as a launch finds what the last run left on disk: the
    /// session reads its crash guard (`PhoneSession.openingBookKey`) as it is
    /// made, so a mark written later is this run's own.
    private func makeParts(
        _ label: String,
        beforeTheSession: (IntegrationWorld, UserDefaults) throws -> Void = { _, _ in }
    ) throws -> Parts {
        let world = try makeIntegrationWorld(label)
        let sounds = SoundEffectService(
            preferences: makeSandboxedPreferences("\(label) Sounds"),
            player: HeldSoundEffectPlayer(holding: false)
        )
        let preferences = makeSandboxedPreferences(label)
        try beforeTheSession(world, preferences)
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let session = PhoneSession(
            library: world.library,
            settings: world.settings,
            soundEffects: sounds,
            notificationCenter: world.notifications,
            autoplayRequests: world.autoplayRequests,
            preferences: preferences,
            makeReader: { book in world.openReader(for: book, nowPlaying: media) }
        )
        addTeardownBlock { session.closeReader() }
        let configFile = try makeSandboxDirectory("\(label) Config").appendingPathComponent("config.json")
        return Parts(
            world: world,
            session: session,
            sounds: sounds,
            preferences: preferences,
            config: makeConfigService(fileURL: configFile)
        )
    }

    /// A model over `parts`.
    private func makeModel(_ parts: Parts) -> PhoneAppModel {
        PhoneAppModel(
            library: parts.world.library,
            settings: parts.world.settings,
            soundEffects: parts.sounds,
            session: parts.session,
            config: parts.config
        )
    }
}
