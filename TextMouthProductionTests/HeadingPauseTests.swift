import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The Mac and iPhone use the same pause and the same chapter boundaries.
@MainActor
final class HeadingPauseTests: XCTestCase {
    /// The manifest remains intact when the listener changes their mind.
    func testOnePauseIsTheLongerOfTheBookAndTheSetting() {
        let pauses = ChapterPauses(afterEachChapter: [0.25, 6, 0])
        XCTAssertEqual(pauses.pause(afterChapter: 0, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: 1, headingPause: 1.5), 6)
        XCTAssertEqual(pauses.pause(afterChapter: 2, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: nil, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: 0, headingPause: 0), 0.25)
        XCTAssertEqual(ChapterPauses.none.pause(afterChapter: 0, headingPause: 0), 0)
    }

    /// Make headings from their actual UTF-16 positions, including any emoji.
    private func chapter(_ text: String, _ titles: [String]) throws -> Chapter {
        let headings = try titles.map { title in
            let match = try XCTUnwrap(text.range(of: title))
            return Heading(level: 1, text: title, characterOffset: match.lowerBound.utf16Offset(in: text))
        }
        return Chapter(text: text, headings: headings)
    }

    /// A group of titles can straddle spine files. Sharing a place or a
    /// blank line also gives the listener one pause.
    func testAdjacentTitlesShareAPauseUntilSomeBodyTextIntervenes() throws {
        let book = try DocumentContent(title: "Survey", author: "", chapters: [
            chapter("Read first.\nPart 2", ["Part 2"]),
            chapter("\nChapter 4\n\nSection A\n🚌 Stops here.\nSection B", ["Chapter 4", "Section A", "Section A", "Section B"]),
            chapter("The route changes.\nSection C", ["Section C"])
        ])
        let headings = book.allHeadings
        XCTAssertEqual(headings.indices.map { ChapterPauses.beginsGroup(at: $0, among: headings, in: book) },
                       [true, false, false, false, true, true])
    }

    /// No audio file, speech synthesizer, system media keys, or VoiceOver.
    /// The callbacks are the player's and the command center's real callbacks.
    private func reader(
        _ format: BookFormat = .audio, chapters: [Chapter]? = nil,
        rules: [SubstitutionRule] = [], skipping: Set<String> = []
    ) throws -> ReaderViewModel {
        let shelf = try LibraryIndexSandbox.capture()
        addTeardownBlock { shelf.restore() }
        let announcements = AnnouncementCapture()
        let previous = ReadingStatsService.shared.stats
        addTeardownBlock { @MainActor in
            announcements.stop()
            ReadingStatsService.shared.endSession()
            ReadingStatsService.shared.stats = previous
            ReadingStatsService.shared.save()
        }
        let defaults = makeSandboxedPreferences("heading-pauses")
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults)
        settings.headingPauseSeconds = 5
        settings.sleepFadeOutDuration = 0
        let audio = ["Opening", "Fares", "Timetable"].map { title in
            Chapter(title: title, text: String(repeating: " ", count: 100), headings: [Heading(level: 1, text: title)])
        }
        let content = DocumentContent(title: "Service guide", author: "", chapters: chapters ?? audio)
        var book = Book(title: content.title, format: format, filePath: "/nowhere/\(UUID())", md5Hash: UUID().uuidString)
        book.skippedHeadingIDs = content.allHeadings.filter { skipping.contains($0.text) }.map(\.id)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings,
            substitutionService: TextSubstitutionService(rules: rules), autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: NotificationCenter(), renderScheduler: SilentQueue(),
            nowPlaying: NowPlayingService(installsSystemIntegrations: false, scheduleRemoteCommandAction: { $0() }),
            sleepTimer: SleepTimerService(userDefaults: defaults)
        )
        reader.silenceSpeechForTesting()
        reader.content = content
        reader.isLoading = false
        addTeardownBlock { @MainActor in reader.close() }
        return reader
    }

    /// Look-ahead cannot render anything the test host might play.
    private final class SilentQueue: SpeechRenderScheduling {
        /// Hold the request without ever starting a voice.
        func render(
            _ request: SpeechRenderRequest, engine: AudioEngineService,
            shouldStart: @escaping @MainActor @Sendable () -> Bool,
            completion: @escaping @MainActor @Sendable (Bool) -> Void
        ) {}
    }

    /// The old heading stays current until the pause ends. A second finish
    /// for the same track cannot extend or repeat the pause.
    func testPauseHoldsTheOldAudioHeadingAndPauseKeySavesTheNextOne() throws {
        let reader = try reader()
        reader.currentCharacterOffset = 98
        reader.chapterPauses = ChapterPauses(afterEachChapter: [0.5])
        let finish = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        reader.nowPlayingService.updateNowPlayingInfo(title: reader.book.title, author: "", isPlaying: true)
        let remaining = reader.timeRemaining
        finish()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        finish()
        XCTAssertTrue(wait === reader.chapterStartAfterPause)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 98))
        XCTAssertTrue(reader.isPlaybackUnderWay)
        XCTAssertTrue(reader.isCurrentlyPlaying)
        XCTAssertFalse(reader.isCurrentlyPaused)
        XCTAssertEqual(reader.timeRemaining, remaining)
        XCTAssertEqual(reader.nowPlayingCoordinator.playingOwnerID, reader.nowPlayingService.ownerID)
        XCTAssertEqual(reader.nowPlayingCoordinator.acceptRemoteCommand(.pause), .success)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertTrue(wait.isCancelled)
        XCTAssertTrue(reader.isCurrentlyPaused)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 0))
    }

    /// An expiring minutes timer uses the same stop as a physical Pause.
    func testMinutesTimerCancelsTheAudioWait() throws {
        let reader = try reader()
        reader.audioPlaybackService.onPlaybackFinished?()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        reader.startSleepTimer(duration: .minutes(30))
        reader.sleepTimerService._expireForTesting()
        XCTAssertTrue(wait.isCancelled)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerExpiredAnnouncement)
    }

    /// With both sources asking for a pause, reaching the chosen end wins.
    func testEndOfHeadingPrecedesAnyAudioWait() throws {
        let reader = try reader()
        reader.chapterPauses = ChapterPauses(afterEachChapter: [6])
        reader.startSleepTimer(duration: .endOfHeading)
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement)
    }

    /// A choice that arrives on another device takes effect without moving
    /// this one, even when it switches a longer global pause off.
    func testSyncedPauseAtTheSamePlaceAppliesToTheOpenReader() throws {
        let reader = try reader()
        var state = reader.book.readingState
        state.localHeadingPause = 0
        reader.takeSyncedReadingState(SyncedReadingState(bookID: reader.book.id, state: state, device: "Phone"))
        XCTAssertEqual(reader.pauseAfterChapter(0), 0)
        state.localHeadingPause = SettingsPolicy.inheritHeadingPause
        reader.takeSyncedReadingState(SyncedReadingState(bookID: reader.book.id, state: state, device: "Phone"))
        XCTAssertEqual(reader.pauseAfterChapter(0), 5)
    }

    /// No play command is sent. A clock tick at a chapter mark can advance
    /// the book in place, keeping exactly the same player and item. A pause
    /// sets the item's precise end at the next mark, independent of rate.
    func testContinuousFileKeepsItsItemAtNoneAndStopsExactlyForAPause() throws {
        let reader = try reader()
        let directory = try AudioTestFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("guide.wav")
        try AudioTestFixtures.writeSilence(to: file, duration: 30)
        let service = reader.audioPlaybackService
        XCTAssertTrue(service.load(url: file))
        defer { service.stop() }
        let item = try XCTUnwrap(service._playerItemForTesting)
        let player = try XCTUnwrap(service._playerForTesting)
        let cross = try XCTUnwrap(service.onChapterMark)
        reader.book.localHeadingPause = 0
        reader.setRecordingBoundary()
        XCTAssertFalse(item.forwardPlaybackEndTime.isValid)
        XCTAssertTrue(cross())
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertTrue(service._playerItemForTesting === item)
        XCTAssertTrue(service._playerForTesting === player)
        XCTAssertNil(reader.chapterStartAfterPause)

        reader.book.localHeadingPause = 1.25
        reader.setAudioSpeed(2)
        reader.setRecordingBoundary()
        XCTAssertFalse(cross())
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 20, accuracy: 0.001)
        XCTAssertEqual(reader.pauseAfterChapter(1), 1.25)
        reader.book.localHeadingPause = 0
        reader.setRecordingBoundary()
        XCTAssertFalse(item.forwardPlaybackEndTime.isValid)
        XCTAssertTrue(cross())
        XCTAssertEqual(reader.currentChapterIndex, 2)
        XCTAssertTrue(service._playerItemForTesting === item)
        XCTAssertFalse(cross(), "No mark after the final chapter")
    }
}
