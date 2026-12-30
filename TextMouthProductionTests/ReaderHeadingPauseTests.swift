import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Exercise the reader and the real command handlers with speech captured
/// in memory. Player items loaded in these tests are never played.
@MainActor
final class ReaderHeadingPauseTests: XCTestCase {
    /// No audio file, speech synthesizer, system media keys, or VoiceOver.
    /// The callbacks are the player's and the command center's real callbacks.
    private func reader(
        _ format: BookFormat = .audio, chapters: [Chapter]? = nil,
        rules: [SubstitutionRule] = [], skipping: Set<String> = [], initialPause: Double = 5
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
        settings.headingPauseSeconds = initialPause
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
            notificationCenter: NotificationCenter(), renderScheduler: SilentRenderQueue(),
            nowPlaying: NowPlayingService(installsSystemIntegrations: false, scheduleRemoteCommandAction: { $0() }),
            sleepTimer: SleepTimerService(userDefaults: defaults)
        )
        reader.silenceSpeechForTesting()
        reader.content = content
        reader.isLoading = false
        addTeardownBlock { @MainActor in reader.close() }
        return reader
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
        // Neither a repeated finish nor a late tick may cross the mark.
        reader.audioPlaybackService.onPositionUpdate?(10)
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

    /// Hold the next file as a package move does. This lets the tests see
    /// the first request to start it without ever loading or playing audio.
    private func audioCommand(
        to expected: TextPlace, file: StaticString = #filePath, line: UInt = #line,
        _ command: (ReaderViewModel) -> Void
    ) throws {
        let reader = try reader()
        let updates = reader.libraryViewModel.bookUpdates
        reader.chapterPauses = ChapterPauses(afterEachChapter: [6])
        updates.packagesWillMove([reader.book.id])
        defer {
            reader.stop()
            updates.packagesDidMove([reader.book.id])
        }
        reader.currentCharacterOffset = 98
        reader.audioPlaybackService.onPlaybackFinished?()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        XCTAssertNil(reader.audioPausedForMove, file: file, line: line)
        command(reader)
        XCTAssertTrue(wait.isCancelled, file: file, line: line)
        XCTAssertFalse(reader.isWaitingOutChapterPause, file: file, line: line)
        XCTAssertNotNil(reader.audioPausedForMove, file: file, line: line)
        XCTAssertEqual(reader.cursorPlace, expected, file: file, line: line)
        XCTAssertNil(reader.audioPlaybackService.loadedURL, file: file, line: line)
    }

    /// Play alone ends the wait, even with a longer manifest pause.
    func testPlayDuringAnAudioPause() throws {
        try audioCommand(to: TextPlace(chapter: 1, offset: 0)) { $0.playOrResume() }
    }

    /// Pausing in the gap consumes it. The next Play starts immediately.
    func testPauseThenPlayDuringAnAudioPause() throws {
        try audioCommand(to: TextPlace(chapter: 1, offset: 0)) { reader in
            reader.pause()
            XCTAssertNil(reader.audioPausedForMove)
            reader.playOrResume()
        }
    }

    /// A skip counts from the position the listener can still inspect.
    func testAudioSkipDuringThePause() throws {
        try audioCommand(to: TextPlace(chapter: 0, offset: 88)) { $0.skipCharacters(count: -10) }
    }

    /// Next Heading hears the pending chapter, without skipping over it.
    func testNextHeadingDuringAnAudioPause() throws {
        try audioCommand(to: TextPlace(chapter: 1, offset: 0)) { $0.nextHeading() }
    }

    /// The current chapter remains available to restart.
    func testRestartDuringAnAudioPause() throws {
        try audioCommand(to: TextPlace(chapter: 0, offset: 0)) { reader in
            reader.navigateTo(chapterIndex: reader.currentChapterIndex, characterOffset: 0)
        }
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

    /// A timer set at the boundary itself must also consume the pending
    /// start, even from a button that would normally start a resting book.
    private func setTimerInPause(_ reader: ReaderViewModel, file: StaticString = #filePath, line: UInt = #line) throws {
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        let next = try XCTUnwrap(reader.headingAfterPause)
        reader.startSleepTimer(duration: .endOfHeading, startPlaybackIfNeeded: true)
        XCTAssertTrue(wait.isCancelled, file: file, line: line)
        XCTAssertFalse(reader.isPlaybackUnderWay, file: file, line: line)
        XCTAssertFalse(reader.sleepTimerService.isActive, file: file, line: line)
        XCTAssertEqual(reader.cursorPlace, next, file: file, line: line)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement, file: file, line: line)
    }

    /// Both tracks are silent and the listener still sees the one that ended.
    func testEndOfHeadingSetDuringTheAudioWaitStopsImmediately() throws {
        let reader = try reader()
        reader.audioPlaybackService.onPlaybackFinished?()
        try setTimerInPause(reader)
        XCTAssertNil(reader.audioPlaybackService.loadedURL)
    }

    /// No word of the following heading is needed to finish this timer.
    func testEndOfHeadingSetDuringTheSpeechWaitStopsImmediately() throws {
        let reader = try waitingReader()
        try setTimerInPause(reader)
        XCTAssertFalse(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.readingStatsService.hasActiveSession)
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

    /// The index of a book of tracks, each a file of its own.
    private func trackIndex(_ titles: [String]) -> BookContentIndex {
        BookContentIndex.build(
            fromChapters: titles.enumerated().map { number, title in
                Chapter(title: title, text: String(repeating: " ", count: 100),
                        headings: [Heading(level: 1, text: title, chapterIndex: number)])
            },
            format: .audio, audioFilePaths: titles.map { "/nowhere/\($0).wav" },
            audioBaseURL: URL(fileURLWithPath: "/nowhere", isDirectory: true)
        )
    }

    /// Tracks put in a new order during the pause (FR17): the same pause ends
    /// with the track that follows there, or with the book. The number of the
    /// old order once played the track that had just ended again.
    func testANewOrderDuringTheWaitDecidesWhatFollows() throws {
        for (order, next) in [(["Fares", "Opening", "Timetable"], 2), (["Timetable", "Fares", "Opening"], nil as Int?)] {
            let reader = try reader()
            reader.content = trackIndex(["Opening", "Fares", "Timetable"]).makeAudioDocumentContent(title: reader.book.title, author: "")
            let updates = reader.libraryViewModel.bookUpdates
            updates.packagesWillMove([reader.book.id])
            defer {
                reader.stop()
                updates.packagesDidMove([reader.book.id])
            }
            reader.audioPlaybackService.onPlaybackFinished?()
            let wait = try XCTUnwrap(reader.chapterStartAfterPause)
            reader.showRearrangedTracks(BookManifestEdit(
                committed: reader.book, index: trackIndex(order), pauses: reader.chapterPauses, title: nil, author: nil
            ))
            XCTAssertEqual(reader.currentChapterIndex, order.firstIndex(of: "Opening"))
            XCTAssertEqual(wait.isCancelled, next == nil)
            XCTAssertEqual(reader.hasFinishedBook, next == nil)
            guard let next else { continue }
            wait.perform()
            XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: next, offset: 0))
            XCTAssertNotNil(reader.audioPausedForMove)
        }
    }

    /// Go Back returns to the track the listener jumped from, also once the tracks are in a new order.
    func testGoBackFollowsItsTrackIntoANewOrder() throws {
        let reader = try reader()
        reader.content = trackIndex(["Opening", "Fares", "Timetable"]).makeAudioDocumentContent(title: reader.book.title, author: "")
        reader.cursorPlace = TextPlace(chapter: 1, offset: 40)
        reader.savePositionForReturn()
        reader.cursorPlace = TextPlace(chapter: 0, offset: 0)
        reader.showRearrangedTracks(BookManifestEdit(
            committed: reader.book, index: trackIndex(["Timetable", "Opening", "Fares"]), pauses: reader.chapterPauses, title: nil, author: nil
        ))
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 0))
        XCTAssertEqual([reader.savedChapterIndex, reader.savedCharacterOffset], [2, 40])
    }

    /// A track with one or more silent sections after its opening.
    /// The recording need never be loaded to test what follows its end.
    private func readerWithCutSection(
        _ titles: [String] = ["Fares"], followedByRecording: Bool = true, initialPause: Double = 5
    ) throws -> ReaderViewModel {
        let reader = try reader(initialPause: initialPause)
        let empty = AudioClip(file: "a.wav", startTime: 1, endTime: 1, empty: true)
        var sections = [AudioSegment(title: "Opening", file: "a.wav", startTime: 0, endTime: 1)]
        for title in titles { sections.append(try XCTUnwrap(AudioSegment(title: title, clips: [empty]))) }
        if followedByRecording {
            sections.append(AudioSegment(title: "Timetable", file: "a.wav", startTime: 1, endTime: 2))
        }
        let chapters = sections.enumerated().map { i, section in
            Chapter(title: section.title, text: String(repeating: " ", count: section.clips.first?.empty == true ? 1 : 10),
                    headings: AudioBookParser.headings(of: section, chapterIndex: i))
        }
        let index = BookContentIndex.build(fromChapters: chapters, format: .audio, audioSegments: sections)
        reader.content = DocumentContent(title: reader.book.title, author: "", chapters: chapters, contentIndex: index)
        reader.audioSegments = sections
        return reader
    }

    /// Sequential navigation chooses the same heading as playback.
    /// Explicit navigation can still reach text and notes at the join.
    func testHeadingCommandsPassOverTwoCutSections() throws {
        let reader = try readerWithCutSection(["Fares", "Tickets"])
        XCTAssertEqual(reader.headingAfterPlaybackStart?.chapterIndex, 3)
        reader.nextHeading()
        XCTAssertEqual(reader.currentChapterIndex, 3)
        reader.previousHeading()
        XCTAssertEqual(reader.currentChapterIndex, 0)
        reader.navigateTo(chapterIndex: 1, characterOffset: 0)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        reader.nextHeading()
        XCTAssertEqual(reader.currentChapterIndex, 3)
    }

    /// A passage in the first of two cut sections keeps that section
    /// in both directions, but leaves its silent neighbor out.
    func testHeadingCommandsKeepACutSectionWithAPassage() throws {
        let reader = try readerWithCutSection(["Fares", "Tickets"])
        try addText(to: reader, passages: [TranscriptFixtures.passage("Children travel free.", chapter: 1, at: 1_000)])
        reader.nextHeading()
        XCTAssertEqual(reader.currentChapterIndex, 1)
        reader.nextHeading()
        XCTAssertEqual(reader.currentChapterIndex, 3)
        reader.previousHeading()
        XCTAssertEqual(reader.currentChapterIndex, 1)
    }

    /// Supply the reader's two pause inputs independently. The manifest
    /// parser currently gives a section book no track pauses of its own.
    /// Hold the next file as for a package move so no sound can start.
    private func checkWaitAcrossCut(
        heading: Double, track: Double, expected: Double, silent: [String] = ["Fares"],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let reader = try readerWithCutSection(silent, initialPause: heading)
        reader.chapterPauses = ChapterPauses(afterEachChapter: [track] + Array(repeating: 9, count: silent.count))
        let updates = reader.libraryViewModel.bookUpdates
        updates.packagesWillMove([reader.book.id])
        defer {
            reader.stop()
            updates.packagesDidMove([reader.book.id])
        }
        let next = TextPlace(chapter: 1 + silent.count, offset: 0)
        XCTAssertEqual(reader.pauseAfterChapter(0), expected, file: file, line: line)
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertEqual(reader.headingAfterPause, heading > 0 ? next : nil, file: file, line: line)
        if expected > 0 {
            XCTAssertNil(reader.audioPausedForMove, file: file, line: line)
            XCTAssertEqual(reader.currentChapterIndex, heading > 0 ? 0 : next.chapter, file: file, line: line)
            try XCTUnwrap(reader.chapterStartAfterPause, file: file, line: line).perform()
        }
        XCTAssertEqual(reader.cursorPlace, next, file: file, line: line)
        XCTAssertNotNil(reader.audioPausedForMove, file: file, line: line)
        XCTAssertFalse(reader.isWaitingOutChapterPause, file: file, line: line)
    }

    /// A heading pause holds A and starts C once.
    func testOneWaitAcrossACutSection() throws {
        try checkWaitAcrossCut(heading: 5, track: 0, expected: 5)
    }

    /// A track pause alone puts the cursor at C before its single wait.
    func testTrackPauseAcrossACutSection() throws {
        try checkWaitAcrossCut(heading: 0, track: 3, expected: 3)
    }

    /// Both sources wait once, for the longer time, over two cuts.
    func testLongerTrackPauseAcrossTwoCutSections() throws {
        try checkWaitAcrossCut(heading: 5, track: 7, expected: 7, silent: ["Fares", "Tickets"])
    }

    /// The listener can also have the longer pause.
    func testLongerHeadingPauseAcrossACutSection() throws {
        try checkWaitAcrossCut(heading: 5, track: 0.25, expected: 5)
    }

    /// With both pauses off, the next file is requested immediately.
    func testNoWaitAcrossTwoCutSections() throws {
        try checkWaitAcrossCut(heading: 0, track: 0, expected: 0, silent: ["Fares", "Tickets"])
    }

    /// The last audible chapter ends the book. Its saved end still
    /// includes the heading left by the cut.
    func testNoWaitWhenTheLastSectionWasCut() throws {
        let reader = try readerWithCutSection(followedByRecording: false)
        reader.book.localEndOfBookBehavior = EndOfBookBehavior.stop.rawValue
        reader.chapterPauses = ChapterPauses(afterEachChapter: [7])
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertTrue(reader.hasFinishedBook)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 1))
        XCTAssertNil(reader.audioPlaybackService.loadedURL)
    }

    /// An audiobook passes over the chapters its listener skips, at Play,
    /// as it plays on, and by the heading commands, as speech does. It read
    /// them all, though Skip Section had said "Section skipped".
    func testAnAudiobookPassesOverTheChaptersItsListenerSkips() throws {
        let reader = try reader(skipping: ["Fares"], initialPause: 0)
        // Held as for a package move, so that no sound can start.
        let updates = reader.libraryViewModel.bookUpdates
        updates.packagesWillMove([reader.book.id])
        defer {
            reader.stop()
            updates.packagesDidMove([reader.book.id])
        }
        let next = TextPlace(chapter: 2, offset: 0)
        XCTAssertEqual(reader.audioPlaybackService.stopsAfterLastClip?(), true, "its recording could be heard")
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertEqual(reader.cursorPlace, next)
        reader.cursorPlace = TextPlace(chapter: 1, offset: 0)
        reader.playAudioChapter()
        XCTAssertEqual(reader.cursorPlace, next)
        // A listener inside it stays there.
        let inside = TextPlace(chapter: 1, offset: 50)
        reader.cursorPlace = inside
        reader.playAudioChapter()
        XCTAssertEqual(reader.cursorPlace, inside)

        reader.cursorPlace = TextPlace(chapter: 0, offset: 0)
        reader.nextHeading()
        XCTAssertEqual(reader.cursorPlace, next)
        reader.previousHeading()
        XCTAssertEqual(reader.currentChapterIndex, 0)
        reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Fares" }))
        XCTAssertEqual(reader.audioPlaybackService.stopsAfterLastClip?(), false, "included again, it follows")
    }

    /// A DAISY part can start with its first chapter, without any recording
    /// of its own. Its new skip covers both chapters before the next part.
    func testASkippedDAISYPartCoversTheRecordingsUnderIt() throws {
        let names = [("Opening", 1), ("Fares", 2), ("Tickets", 3), ("Timetable", 1)]
        let sections = try names.enumerated().map { index, entry in
            let clip = AudioClip(file: "a.wav", startTime: Double(index), endTime: Double(index + 1))
            var segment = try XCTUnwrap(AudioSegment(title: entry.0, clips: [clip], level: entry.1))
            if index == 1 { segment.headingsBefore = [AudioSectionHeading(title: "Prices", level: 1)] }
            return segment
        }
        let chapters = sections.enumerated().map { index, segment in
            Chapter(title: segment.title, text: String(repeating: " ", count: 10),
                    headings: AudioBookParser.headings(of: segment, chapterIndex: index))
        }
        let reader = try reader(chapters: chapters, initialPause: 0)
        reader.audioSegments = sections
        let part = try XCTUnwrap(reader.headings.first { $0.text == "Prices" })
        reader.book.skippedHeadingIDs = [part.id]
        XCTAssertFalse(reader.skipsAudioChapter(1), "The old choice ended where Fares started.")
        reader.book.setSkippedHeadings([SkippedHeading(part, includesSubheadings: true)])
        reader.measureSkippedSections()
        XCTAssertEqual(reader.book.skippedHeadings?.first?.length, 20)
        XCTAssertEqual(chapters.indices.map(reader.skipsAudioChapter), [false, true, true, false])
        XCTAssertEqual(reader.headingAfterPlaybackStart?.text, "Timetable")
        reader.nextHeading()
        XCTAssertEqual(reader.currentChapterIndex, 3)
        reader.previousHeading()
        XCTAssertEqual(reader.currentChapterIndex, 0)
    }

    /// A skip by seconds lands beyond a chapter the listener skips, or at
    /// the book's own end or start. Inside such a chapter it moves within it.
    func testASkipBySecondsPassesOverASkippedChapter() throws {
        let reader = try reader(initialPause: 0)
        let skips: [(skipped: Int, from: TextPlace, ticks: Int, to: TextPlace)] = [
            (1, TextPlace(chapter: 0, offset: 80), 50, TextPlace(chapter: 2, offset: 0)),
            (1, TextPlace(chapter: 2, offset: 20), -50, TextPlace(chapter: 0, offset: 70)),
            (1, TextPlace(chapter: 1, offset: 20), 50, TextPlace(chapter: 1, offset: 70)),
            (2, TextPlace(chapter: 1, offset: 80), 50, TextPlace(chapter: 2, offset: 99)),
            (0, TextPlace(chapter: 1, offset: 20), -50, TextPlace(chapter: 0, offset: 0)),
        ]
        for (skipped, from, ticks, to) in skips {
            reader.book.skippedHeadingIDs = [reader.headings[skipped].id]
            reader.cursorPlace = from
            reader.skipCharacters(count: ticks)
            XCTAssertEqual(reader.cursorPlace, to)
        }
    }

    /// A timer for the end of the heading stops where the chapter playing ends, and Play goes on with the next one not skipped.
    func testEndOfHeadingStopsBeforeASkippedChapter() throws {
        let reader = try reader(skipping: ["Fares"], initialPause: 0)
        reader.startSleepTimer(duration: .endOfHeading)
        XCTAssertEqual(reader.sleepTimerNextHeading?.text, "Timetable")
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 2, offset: 0))
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement)
    }

    /// The time remaining leaves out a chapter skipped ahead, from the moment it is skipped (FU143). A listener inside it
    /// hears it to its end, so there it counts.
    func testAnAudiobooksTimeRemainingLeavesOutTheChaptersSkippedAhead() throws {
        let reader = try reader(initialPause: 0)
        let whole = reader.timeRemaining, chapter = whole / 3
        let fares = try XCTUnwrap(reader.headings.first { $0.text == "Fares" })
        reader.toggleHeadingSkip(fares)
        for (place, left) in [
            (TextPlace(chapter: 0, offset: 0), chapter * 2), (TextPlace(chapter: 0, offset: 50), chapter * 1.5),
            (TextPlace(chapter: 1, offset: 0), chapter), (TextPlace(chapter: 1, offset: 50), chapter * 1.5),
            (TextPlace(chapter: 2, offset: 0), chapter),
        ] {
            reader.cursorPlace = place
            XCTAssertEqual(reader.timeRemaining, left, accuracy: 0.001, "\(place)")
        }
        reader.cursorPlace = TextPlace(chapter: 0, offset: 0)
        reader.toggleHeadingSkip(fares)
        XCTAssertEqual(reader.timeRemaining, whole, accuracy: 0.001)
    }

    /// With every later chapter skipped, the book ends where it stands.
    func testAnAudiobookEndsBeforeItsSkippedLastChapters() throws {
        let reader = try reader(skipping: ["Fares", "Timetable"], initialPause: 0)
        reader.book.localEndOfBookBehavior = EndOfBookBehavior.stop.rawValue
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertTrue(reader.hasFinishedBook)
        XCTAssertNil(reader.audioPlaybackService.loadedURL)
    }

    /// Put the words that remain after the cut into the reader's index.
    private func addText(
        to reader: ReaderViewModel, sentences: [TranscriptSentence] = [], passages: [TranscriptPassage]? = nil
    ) throws {
        let index = try XCTUnwrap(reader.content?.contentIndex)
        var words = TranscriptFixtures.transcript([("a.wav", 2_000, sentences)])
        words.source = .daisyNarration
        words.passages = passages
        let chapters = TranscriptTextBuilder.chapters(of: words, over: index, bookFileName: "")
        let text = try XCTUnwrap(TranscriptTextBuilder.text(of: chapters, bookTitle: reader.book.title, bookAuthor: ""))
        let layer = TranscriptTextBuilder.index(of: text, from: words, fingerprint: .init(source: .ofNoFile, cache: .ofNoFile))
        reader.content?.transcript = TranscriptText(chapters: text.chapters, index: layer)
    }

    /// Two cut sentences share one time. Text begins at the first one
    /// unless the listener has chosen a particular place in the words.
    func testTextReadsEverySentenceOfACutHeading() throws {
        let reader = try readerWithCutSection()
        let sentences = ["One fare each.", "Children travel free."].map { text in
            var sentence = TranscriptFixtures.sentence(text, from: 1_000, to: 1_000)
            sentence.silentChapter = 1
            return sentence
        }
        try addText(to: reader, sentences: sentences)
        XCTAssertTrue(reader.isSilentSection(1))
        reader.prefersNarrationText = true
        reader.currentChapterIndex = 1
        XCTAssertFalse(reader.isSilentSection(1))
        let text = try XCTUnwrap(reader.content?.transcript)
        let entries = try XCTUnwrap(text.index.chapter(1)?.sentences)
        XCTAssertEqual(entries.count, 2)
        let first = try XCTUnwrap(entries.first?.characterOffset)
        let second = try XCTUnwrap(entries.last?.characterOffset)
        XCTAssertEqual(reader.narrationSpeech?.offset, first)

        // A note in the first sentence must never be offered for
        // removal when the listener goes to a word in the second.
        var note = Bookmark(number: 2, chapterIndex: 1, characterOffset: 0, label: "Fare")
        note.passage = try XCTUnwrap(text.mark(atTextOffset: first + 4, heardAt: 0, inChapter: 1))
        reader.bookmarks = [note]
        reader.passageCursor = try XCTUnwrap(text.passage(atTextOffset: second + 9, heardAt: 0, inChapter: 1))
        XCTAssertEqual(reader.narrationSpeech?.offset, second + 9)
        XCTAssertNil(reader.bookmarkAtCursor)
        reader.cursorPlace = note.textPlace(in: text)
        XCTAssertEqual(reader.narrationSpeech?.offset, first + 4)
        XCTAssertEqual(reader.bookmarkAtCursor?.id, note.id)
    }

    /// A cut at the start and the first surviving sentence share zero.
    /// Choosing that recording's words must pass over the cut text.
    func testChoosingTheWordsAfterACutOpeningSkipsOnlyTheCutText() throws {
        let reader = try readerWithCutSection()
        var cut = TranscriptFixtures.sentence("Weekdays.", from: 1_000, to: 1_000)
        cut.silentChapter = 2
        let next = TranscriptFixtures.sentence("Doors open at six.", from: 1_000, to: 2_000)
        try addText(to: reader, sentences: [cut, next])
        reader.prefersNarrationText = true
        reader.currentChapterIndex = 2
        let text = try XCTUnwrap(reader.content?.transcript)
        let entries = try XCTUnwrap(text.index.chapter(2)?.sentences)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(reader.narrationSpeech?.offset, entries.first?.characterOffset)
        let surviving = try XCTUnwrap(entries.last?.characterOffset)
        reader.passageCursor = try XCTUnwrap(text.passage(atTextOffset: surviving, heardAt: 0, inChapter: 2))
        XCTAssertEqual(reader.narrationSpeech?.offset, surviving)
    }

    /// The voice still has a turn between the two recorded sections,
    /// with a wait on each side, when the narrator omitted a passage.
    func testCutSectionStillSpeaksItsUnrecordedPassageBetweenWaits() throws {
        let reader = try readerWithCutSection()
        try addText(to: reader, passages: [TranscriptFixtures.passage("Children travel free.", chapter: 1, at: 1_000)])
        let updates = reader.libraryViewModel.bookUpdates
        updates.packagesWillMove([reader.book.id])
        defer {
            reader.stop()
            updates.packagesDidMove([reader.book.id])
        }
        reader.chapterPauses = ChapterPauses(afterEachChapter: [7, 0.25])
        XCTAssertEqual(reader.pauseAfterChapter(0), 7)
        XCTAssertEqual(reader.pauseAfterChapter(1), 5)
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertEqual(reader.headingAfterPause, TextPlace(chapter: 1, offset: 0))
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertEqual(reader.speechService.currentText, "Children travel free.")
        finishSpeech(reader)
        XCTAssertEqual(reader.headingAfterPause, TextPlace(chapter: 2, offset: 0))
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertEqual(reader.currentChapterIndex, 2)
        XCTAssertNotNil(reader.audioPausedForMove)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertNil(reader.audioPlaybackService.loadedURL)
    }

    /// A timer for the end of A stops at the next playable heading
    /// before the wait, just as it does across muted text chapters.
    func testEndOfHeadingStopsBeforeTheSectionAfterACut() throws {
        let reader = try readerWithCutSection()
        reader.startSleepTimer(duration: .endOfHeading)
        XCTAssertEqual(reader.sleepTimerNextHeading?.chapterIndex, 2)
        reader.audioPlaybackService.onPlaybackFinished?()
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 2, offset: 0))
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement)
    }

    /// A loop with no audio or spoken passages would report the end
    /// again immediately. Hold any attempted restart to bound the test.
    func testLoopStopsWhenAllTheAudioWasCut() throws {
        let reader = try readerWithCutSection()
        let empty = try XCTUnwrap(reader.audioSegments.first { $0.clips.first?.empty == true })
        reader.audioSegments = Array(repeating: empty, count: reader.audioSegments.count)
        reader.book.localEndOfBookBehavior = EndOfBookBehavior.loop.rawValue
        let updates = reader.libraryViewModel.bookUpdates
        updates.packagesWillMove([reader.book.id])
        defer {
            reader.stop()
            updates.packagesDidMove([reader.book.id])
        }
        reader.handleEndOfBook()
        XCTAssertTrue(reader.hasFinishedBook)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertNil(reader.audioPausedForMove)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }

    /// A DAISY chapter can end inside a file. Stop the item there, even if
    /// the next clock tick comes late. Loading clips alone plays no audio.
    func testTheLastClipStopsBeforeTheNextHeadingsWords() throws {
        let reader = try reader()
        let directory = try AudioTestFixtures.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("tickets.wav")
        try AudioTestFixtures.writeSilence(to: file, duration: 4)
        let service = reader.audioPlaybackService
        defer { service.stop() }
        let chain = try XCTUnwrap(AudioClipChain(clips: [
            .init(url: file, start: 0, end: 1),
            .init(url: file, start: 1, end: 2.05)
        ]))
        XCTAssertFalse(service.loadClip(-1, of: chain))
        XCTAssertFalse(service.loadClip(Int.max, of: chain))
        XCTAssertTrue(service.loadClip(0, of: chain))
        let item = try XCTUnwrap(service._playerItemForTesting)
        XCTAssertFalse(item.forwardPlaybackEndTime.isValid)
        XCTAssertTrue(service.loadClip(1, of: chain))
        XCTAssertTrue(service._playerItemForTesting === item)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 2.05, accuracy: 0.001)
        reader.book.localHeadingPause = 0
        service.refreshClipBoundary()
        XCTAssertFalse(item.forwardPlaybackEndTime.isValid)
        XCTAssertTrue(service.loadClip(1, of: chain.cut(at: 1.75)))
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 1.75, accuracy: 0.001)
    }

    /// Report a natural end with the speech service idle, as both paths do.
    private func finishSpeech(_ reader: ReaderViewModel) {
        reader.speechService.stop()
        reader.speechService.onUtteranceFinished?()
    }

    /// A chapter with enough opening text to move back to it during the gap.
    private func waitingReader() throws -> ReaderViewModel {
        let opening = try headingPauseChapter("Opening\nWalk along the platform.", ["Opening"])
        let fares = try headingPauseChapter("Fares\nShow a ticket.", ["Fares"])
        let reader = try reader(.txt, chapters: [opening, fares])
        reader.play()
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        reader.currentCharacterOffset = "Opening\nWalk along the ".utf16.count
        finishSpeech(reader)
        XCTAssertTrue(reader.isWaitingOutChapterPause)
        return reader
    }

    /// The heading shown and handed to the formatted text changes at the
    /// end of the wait. The listening session and the AirPods stay with it.
    func testFollowingAndNowPlayingAcrossTheWait() throws {
        let reader = try waitingReader()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        let resting = reader.cursorPlace
        reader.speechService.onWordSpoken?(NSRange(location: 0, length: 7), "Opening")
        XCTAssertEqual(reader.cursorPlace, resting)
        reader.refreshPlaybackUI()
        XCTAssertEqual(reader.displayChapterIndex, 0)
        XCTAssertEqual(reader.currentHeadingPosition.heading?.text, "Opening")
        XCTAssertFalse(reader.speechService.isSpeaking)
        XCTAssertTrue(reader.isPlaybackUnderWay)
        XCTAssertTrue(reader.isCurrentlyPlaying)
        XCTAssertTrue(reader.readingStatsService.hasActiveSession)
        XCTAssertEqual(reader.nowPlayingCoordinator.playingOwnerID, reader.nowPlayingService.ownerID)
        XCTAssertNil(reader.lastAnnouncement)

        // Expire the work item without making the suite sleep five seconds.
        wait.perform()
        reader.refreshPlaybackUI()
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertEqual(reader.displayChapterIndex, 1)
        XCTAssertEqual(reader.currentHeadingPosition.heading?.text, "Fares")
        XCTAssertEqual(reader.speechService.currentText, "Fares\nShow a ticket.")
        XCTAssertTrue(reader.readingStatsService.hasActiveSession)
    }

    /// The wait can finish during Where Am I? without speaking over it or
    /// routing a text chapter through the audiobook player.
    func testWhereAmIHoldsTheNextSpokenHeadingThroughItsEndSound() throws {
        let reader = try waitingReader()
        let end = WhereAmIEndSoundClock(holdingFor: reader)
        reader.whereAmI()
        XCTAssertTrue(reader.isWhereAmISpeaking)
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertTrue(reader.isChapterHeldByWhereAmI)
        XCTAssertTrue(reader.isPlaybackUnderWay)
        XCTAssertFalse(reader.speechService.isSpeaking)
        reader.whereAmIAnnouncementFinished()
        XCTAssertTrue(reader.isWhereAmIEndSoundPlaying)
        XCTAssertEqual(reader.currentChapterIndex, 0)
        end.passEndSound()
        XCTAssertFalse(reader.isChapterHeldByWhereAmI)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.speechService.currentText, "Fares\nShow a ticket.")
    }

    /// Closing the window must leave no start for a late callback to revive.
    func testClosingDuringASpeechWaitCancelsTheStart() throws {
        let reader = try waitingReader()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        reader.close()
        XCTAssertTrue(wait.isCancelled)
        wait.perform()
        XCTAssertFalse(reader.speechService.isSpeaking)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertNil(reader.headingAfterPause)
        XCTAssertFalse(reader.readingStatsService.hasActiveSession)
    }

    /// A toggle sent through the remote command center pauses a silent
    /// book too. Resuming it must not ask for another wait.
    func testRemoteToggleThenPlayStartsAtTheHeadingImmediately() throws {
        let reader = try waitingReader()
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        let commands = reader.nowPlayingCoordinator
        XCTAssertEqual(commands.acceptRemoteCommand(.togglePlayPause), .success)
        XCTAssertTrue(wait.isCancelled)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertFalse(reader.readingStatsService.hasActiveSession)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 0))
        XCTAssertEqual(commands.acceptRemoteCommand(.play), .success)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.speechService.currentText, "Fares\nShow a ticket.")
    }

    /// Explicit Play alone ends a listener's wait.
    func testPlayFinishesTheWait() throws {
        let reader = try waitingReader()
        reader.playOrResume()
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertEqual(reader.currentChapterIndex, 1)
    }

    /// The next heading is still the one the listener hasn't heard.
    func testNextHeadingTakesOverTheWait() throws {
        let reader = try waitingReader()
        reader.nextHeading()
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.libraryViewModel.bookByID(reader.book.id)?.readingPosition?.chapterIndex, 1)
        XCTAssertEqual(reader.lastAnnouncement, "Heading: Fares")
    }

    /// Restart the chapter that is still current and hear it at once.
    func testRestartingTheChapterReplacesThePendingStart() throws {
        let reader = try waitingReader()
        reader.navigateTo(chapterIndex: reader.currentChapterIndex, characterOffset: 0)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 0))
        XCTAssertTrue(reader.speechService.currentText.hasPrefix("Opening"))
    }

    /// A time skip uses the usual book clock and starts where it landed.
    func testSkipFromThePauseMovesImmediately() throws {
        let reader = try waitingReader()
        let before = reader.currentCharacterOffset
        reader.skipByTime(seconds: -1)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertLessThan(reader.currentCharacterOffset, before)
        XCTAssertEqual(reader.currentChapterIndex, 0)
        let saved = try XCTUnwrap(reader.libraryViewModel.bookByID(reader.book.id)?.readingPosition)
        XCTAssertEqual(saved.characterOffset, reader.currentCharacterOffset)
    }

    /// Expiry while both voices are silent still ends the session.
    func testMinutesTimerDuringASpeechWaitStopsThere() throws {
        let reader = try waitingReader()
        reader.startSleepTimer(duration: .minutes(30))
        reader.sleepTimerService._expireForTesting()
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertFalse(reader.readingStatsService.hasActiveSession)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerExpiredAnnouncement)
        reader.play()
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }

    /// An internal heading uses the same cut in the direct utterance and
    /// the render signature. Speech on each side maps to the printed text.
    func testAnInlinePauseSurvivesEditsAndKeepsWordOffsets() throws {
        let text = "Index\n🚏 Rd. 5\nFares\nPay here."
        let chapter = try headingPauseChapter(text, ["Index", "Fares"])
        let rule = SubstitutionRule(name: "Road", pattern: "Rd.", replacement: "Road number", isRegex: false)
        let reader = try reader(.txt, chapters: [chapter], rules: [rule])
        let prepared = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
        let request = reader.renderRequest(for: prepared)
        XCTAssertEqual(request.text, "Index\n🚏 Road number 5\n")
        reader.play()
        XCTAssertTrue(reader.speechService.usingDirectMode)
        XCTAssertEqual(reader.speechService.currentText, request.text)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        finishSpeech(reader)
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        XCTAssertEqual(reader.headingAfterPause?.offset, chapter.headings.last?.characterOffset)
        wait.perform()
        XCTAssertEqual(reader.speechService.currentText, "Fares\nPay here.")
        reader.speechService.onWordSpoken?(NSRange(location: "Fares\n".utf16.count, length: 3), "Pay")
        XCTAssertEqual(reader.currentCharacterOffset, "Index\n🚏 Rd. 5\nFares\n".utf16.count)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        // Jump back across the cut and hear the preceding section immediately.
        reader.navigateTo(chapterIndex: 0, characterOffset: 0)
        XCTAssertEqual(reader.speechService.currentText, request.text)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }

    /// A substitution can put a heading's mapped offset inside a single
    /// character. The voice must get its first word, never an empty slice.
    func testACutInsideTheFirstSpokenCharacterKeepsTheWholeWord() throws {
        let chapters = try [headingPauseChapter("\nTickets\nShow one.", ["Tickets"]), headingPauseChapter("\nFares", ["Fares"])]
        let reader = try reader(.txt, chapters: chapters, rules: [
            SubstitutionRule(pattern: "\nT", replacement: "🚌 T"),
            SubstitutionRule(pattern: "\nF", replacement: "e\u{301} F")
        ])
        for (index, expected) in ["🚌 Tickets\nShow one.", "e\u{301} Fares"].enumerated() {
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: index))
            XCTAssertEqual(speech.text, expected)
            XCTAssertEqual(reader.renderRequest(for: speech).text, speech.text)
        }
    }

    /// A chapter that starts at offset zero includes words put there by
    /// a substitution, both after an automatic wait and after Pause and Play.
    func testTheChapterAfterAWaitKeepsItsInsertedOpening() throws {
        let reader = try reader(.txt, chapters: [
            headingPauseChapter("Start here.", []),
            headingPauseChapter("Tickets\nShow one.", ["Tickets"]),
            headingPauseChapter("Fares\nPay here.", ["Fares"])
        ], rules: [SubstitutionRule(pattern: "^", replacement: "Entry: ", isRegex: true)])
        reader.play()
        finishSpeech(reader)
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertEqual(reader.speechService.currentText, "Entry: Tickets\nShow one.")
        finishSpeech(reader)
        XCTAssertTrue(reader.isWaitingOutChapterPause)
        reader.pause()
        reader.playOrResume()
        XCTAssertEqual(reader.speechService.currentText, "Entry: Fares\nPay here.")
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }

    /// The timer owns an internal cut too. Play after the stop speaks the heading.
    func testEndOfHeadingInsideAChapterComesBeforeItsPause() throws {
        let part = try headingPauseChapter("Terms\nWho can ride.\nFares\nWhere to pay.", ["Terms", "Fares"])
        let reader = try reader(.txt, chapters: [part])
        reader.play()
        reader.startSleepTimer(duration: .endOfHeading)
        finishSpeech(reader)
        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertEqual(reader.currentCharacterOffset, part.headings.last?.characterOffset)
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement)
        reader.play()
        XCTAssertEqual(reader.speechService.currentText, "Fares\nWhere to pay.")
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }

    /// A rule leaves nothing to hear before the next chapter's first title.
    /// The timer stops there even though the printed heading isn't at zero.
    func testEndOfHeadingPrecedesTheWaitAfterAnUnspokenLead() throws {
        let reader = try reader(.txt, chapters: [
            headingPauseChapter("Tickets\nShow one.", ["Tickets"]),
            headingPauseChapter("Omit this.\nFares\nPay here.", ["Fares"])
        ], rules: [SubstitutionRule(pattern: "Omit this.", replacement: "")])
        reader.play()
        reader.startSleepTimer(duration: .endOfHeading)
        finishSpeech(reader)
        XCTAssertFalse(reader.sleepTimerService.isActive)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: "Omit this.\n".utf16.count))
        XCTAssertEqual(reader.lastAnnouncement, ReaderViewModel.sleepTimerStoppedAtHeadingEndAnnouncement)
        reader.play()
        XCTAssertEqual(reader.speechService.currentText, "Fares\nPay here.")
    }

    /// A skipped section, an untitled chapter and the rest of a group of
    /// titles don't earn a pause. The first title does.
    func testOnePauseForSuccessiveTitlesAcrossChapterFiles() throws {
        let reader = try reader(.txt, chapters: [
            headingPauseChapter("Read this.", []),
            headingPauseChapter("Details\nPast timetables.", ["Details"]),
            headingPauseChapter("Still here.\nPart Two", ["Part Two"]),
            headingPauseChapter("\nTickets\nExchanges\nShow the receipt.", ["Tickets", "Exchanges"])
        ], skipping: ["Details"])
        reader.play()
        finishSpeech(reader)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.speechService.currentText, "Still here.\n")
        finishSpeech(reader)
        let wait = try XCTUnwrap(reader.chapterStartAfterPause)
        wait.perform()
        XCTAssertEqual(reader.speechService.currentText, "Part Two")
        finishSpeech(reader)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
        XCTAssertEqual(reader.speechService.currentText, "\nTickets\nExchanges\nShow the receipt.")
        finishSpeech(reader)
        XCTAssertFalse(reader.isWaitingOutChapterPause, "Never wait after the book ends")
    }

    /// A substitution can remove a title and leave its entire chapter silent.
    /// Keep one wait after prose, then none between the remaining titles.
    func testMutedChaptersDoNotConsumeOrMultiplyAGroupPause() throws {
        let reader = try reader(.txt, chapters: [
            headingPauseChapter("Start\nRead this.", ["Start"]),
            headingPauseChapter("Part Two", ["Part Two"]),
            headingPauseChapter("Fares", ["Fares"]),
            headingPauseChapter("Details\nOmit.", ["Details"]),
            headingPauseChapter("Tickets\nShow one.", ["Tickets"])
        ], rules: [
            SubstitutionRule(pattern: "Part Two", replacement: ""),
            SubstitutionRule(pattern: "Details\nOmit.", replacement: "")
        ])
        reader.play()
        finishSpeech(reader)
        XCTAssertEqual(reader.headingAfterPause, TextPlace(chapter: 2, offset: 0))
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertEqual(reader.speechService.currentText, "Fares")
        finishSpeech(reader)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertEqual(reader.speechService.currentText, "Tickets\nShow one.")
    }

    /// Enabling a pause in a one-chapter book takes effect at the next
    /// heading. Moving through several stops restarts the current word once.
    func testEnablingAPauseRecutsTheSpokenChapterFromTheCurrentWord() async throws {
        let chapter = try headingPauseChapter("Opening\nKeep this word.\nFares\nPay here.", ["Opening", "Fares"])
        let reader = try reader(.txt, chapters: [chapter], initialPause: 0)
        reader.play()
        XCTAssertEqual(reader.speechService.currentText, chapter.text)
        let generation = reader.chapterPlaybackGeneration
        for seconds in [0.25, 0.5, 1.75, 2] { reader.settingsViewModel.headingPauseSeconds = seconds }
        let offset = "Opening\nKeep ".utf16.count
        reader.speechService.onWordSpoken?(NSRange(location: offset, length: 4), "this")
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation)
        let cut = await eventually { reader.utteranceRange != nil }
        XCTAssertTrue(cut)
        XCTAssertTrue(reader.speechService.usingDirectMode)
        XCTAssertEqual(reader.speechService.currentText, "this word.\n")
        XCTAssertEqual(reader.currentCharacterOffset, offset)
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation + 1)
        finishSpeech(reader)
        XCTAssertEqual(reader.pauseAfterChapter(nil), 2)
        try XCTUnwrap(reader.chapterStartAfterPause).perform()
        XCTAssertEqual(reader.speechService.currentText, "Fares\nPay here.")
    }

    /// A book-specific setting must never wake the book, even after the
    /// slider has had time to settle.
    func testEnablingAPauseLeavesAPausedBookAlone() async throws {
        let chapter = try headingPauseChapter("Opening\nKeep this word.\nFares\nPay here.", ["Opening", "Fares"])
        let reader = try reader(.txt, chapters: [chapter], initialPause: 0)
        reader.play()
        reader.pause()
        let generation = reader.chapterPlaybackGeneration
        reader.book.localHeadingPause = 2
        let restarted = await eventually(timeout: 0.6) { reader.chapterPlaybackGeneration != generation }
        XCTAssertFalse(restarted)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertNil(reader.chapterStartAfterPause)
    }

    /// A section cut before the choice changed finishes on its own path.
    /// None means no scheduled wait or background hold at that old cut.
    func testTurningOffPausesBeforeACutContinuesImmediately() throws {
        let chapter = try headingPauseChapter("Terms\nWho can ride.\nFares\nPay here.", ["Terms", "Fares"])
        let reader = try reader(.txt, chapters: [chapter])
        reader.play()
        XCTAssertEqual(reader.speechService.currentText, "Terms\nWho can ride.\n")
        reader.book.localHeadingPause = 0
        finishSpeech(reader)
        XCTAssertNil(reader.chapterStartAfterPause)
        XCTAssertNil(reader.headingAfterPause)
        XCTAssertEqual(reader.currentCharacterOffset, chapter.headings.last?.characterOffset)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertEqual(reader.speechService.currentText, chapter.text)
    }

    /// With None even the rendered text is the old full chapter. Reader
    /// time estimates count the same book content at every pause setting.
    func testNonePreservesWholeChaptersAndBookTime() throws {
        let part = try headingPauseChapter("Terms\nWho can ride.\nFares\nWhere to pay.", ["Terms", "Fares"])
        let reader = try reader(.txt, chapters: [part, headingPauseChapter("Refunds\nApply here.", ["Refunds"])])
        let total = reader.totalEstimatedTime
        let heading = try XCTUnwrap(reader.headings.first)
        let section = reader.timeEstimateForHeading(heading)
        reader.book.localHeadingPause = 0
        XCTAssertEqual(reader.totalEstimatedTime, total)
        XCTAssertEqual(reader.timeRemaining, total)
        XCTAssertEqual(reader.timeEstimateForHeading(heading), section)
        let prepared = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
        XCTAssertEqual(reader.renderRequest(for: prepared).text, part.text)
        reader.play()
        XCTAssertNil(reader.utteranceRange)
        XCTAssertEqual(reader.speechService.currentText, part.text)
        finishSpeech(reader)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertFalse(reader.isWaitingOutChapterPause)
    }
}
