import Accessibility
import Combine
import SwiftUI
import UIKit
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A reader sheet posts one announcement. Only the finish of those exact
/// words or the wait limit should start the book while VoiceOver runs (B50).
@MainActor
final class PhoneSheetFarewellTests: XCTestCase {
    /// Check the actual priority passed to iOS without posting any speech.
    /// A direct answer interrupts but yields to the listener's next action.
    func testOnlyHighInterruptsVoiceOver() {
        XCTAssertEqual(VoiceOverAnnouncer.speechPriority(for: .medium), .low)
        XCTAssertEqual(VoiceOverAnnouncer.speechPriority(for: .low), .low)
        XCTAssertEqual(VoiceOverAnnouncer.speechPriority(for: .high), .default)
    }

    /// A private coordinator lets the test send commands directly. No
    /// reader in this fixture registers with the system's media controls.
    private lazy var media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })

    /// The phone bundle's stopped reader fixture (Q11). There is no
    /// file to load. The timer belongs to this reader alone.
    private func makeReader() -> ReaderViewModel {
        let defaults = makeSandboxedPreferences("ReaderReplies")
        let timer = SleepTimerService(userDefaults: defaults, registry: SleepTimerRegistry())
        let book = Book(title: "Notices", format: .txt, filePath: "/Users/reader/Notices.txt", md5Hash: UUID().uuidString)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let settings = SettingsViewModel(initializeServices: false)
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings, nowPlaying: media, sleepTimer: timer
        )
        reader.silenceSpeechForTesting()
        reader.content = nil
        reader.isLoading = false
        return reader
    }

    /// A remote Play pauses the reader behind. Let its pause end the
    /// shared fade, just as a real pause does, with no sound or system keys.
    func testRemotePlayTellsTheListenerWhenTheOtherReadersFadeEnds() {
        let reader = makeReader()
        let timer = reader.sleepTimerService
        defer {
            timer.stop()
            reader.close()
        }
        let first = UUID()
        media.setup(
            ownerID: first, onPlay: {}, onPause: { timer.stop() }, onAudioRouteInvalidated: {},
            onAudioRouteChangePause: {}, onTogglePlayPause: {}, onSkipForward: {}, onSkipBackward: {},
            isCurrentlyPlaying: { timer.isActive }, bluetoothMonitoring: false
        )
        timer.start(duration: .endOfBook, ownerID: first, onExpire: {}, fadeOutDuration: 10)
        timer._expireForTesting()
        XCTAssertTrue(timer.isFadingOut)
        media.updateNowPlayingInfo(ownerID: first, title: "Guide", author: "", isPlaying: true)
        reader.nowPlayingService.focus()
        let posts = VoiceOverAnnouncer.collectingAnnouncements {
            XCTAssertEqual(self.media.dispatchNow(.play, isSuppressed: false), .success)
        }
        XCTAssertFalse(timer.isActive)
        XCTAssertEqual(posts.map(\.message), [SleepTimerHandOverWording.fadeEndedByTheMove])
    }

    /// A sheet over the screen keeps a book that waited for its conversion
    /// from starting by itself (FU81); a locked iPhone, where nobody is in
    /// the sheet, doesn't.
    func testASheetKeepsAConvertedBookFromStartingByItself() {
        let reader = makeReader()
        defer {
            reader.sleepTimerService.stop()
            reader.close()
        }
        let library = reader.libraryViewModel
        library.listenerPlace = { .library }
        library.isScreenCovered = { false }
        XCTAssertFalse(reader.windowStanding.forbidsStartingUnasked)
        library.isScreenCovered = { true }
        XCTAssertTrue(reader.windowStanding.forbidsStartingUnasked)
        library.listenerPlace = { .away }
        XCTAssertFalse(reader.windowStanding.forbidsStartingUnasked)
    }

    /// Exercise all three immediate reader replies in the phone bundle.
    /// A private timer, no file and a no-op Play keep the test silent.
    func testReaderAnswersInterruptAndANewPlaceInvalidatesAnOldJump() {
        let reader = makeReader()
        let settings = reader.settingsViewModel
        let original = settings.bookContentMode
        defer {
            reader.sleepTimerService.stop()
            settings.bookContentMode = original
            reader.close()
        }
        var posts: [VoiceOverAnnouncement] = []
        let model = PhoneReaderModel(
            currentReader: { reader }, readers: Empty().eraseToAnyPublisher(),
            playOrPause: {}, play: {},
            post: { posts.append($0) }, schedule: { _, work in work() }
        )
        reader.isLoading = true
        XCTAssertFalse(model.openSearch())
        reader.isLoading = false
        model.showTextTheNextWay()
        reader.startSleepTimer(duration: .endOfBook)
        model.restartSleepTimer()
        XCTAssertEqual(posts.map(\.priority), [.high, .high, .high])

        let stillHere = PhoneAnnouncer.atPlace(of: reader)
        XCTAssertTrue(stillHere())
        reader.unlockPrompt = UnlockPromptState()
        XCTAssertFalse(stillHere(), "The password question already names this book")
        reader.unlockPrompt = nil
        XCTAssertTrue(stillHere())
        reader.pendingMoveGeneration += 1
        XCTAssertFalse(stillHere())
    }

    /// The AirPods' restart gesture, by the hook the app fills (B131): its words
    /// wait their turn behind VoiceOver's own, as a shake's do, and the book
    /// starts after them. The two once began together.
    func testTheRestartGestureSaysItsWordsThenStartsTheBook() {
        // Behind another app the reader's own command answers, and would play aloud.
        guard PlatformApplication.isActive else { return XCTFail("The tests' app is not in front") }
        let reader = makeReader()
        reader.content = DocumentContent(
            title: "Notices", author: "", chapters: [Chapter(title: "One", text: "A single sentence.", headings: [])]
        )
        var plays = 0
        let model = PhoneReaderModel(
            currentReader: { reader }, readers: Empty().eraseToAnyPublisher(),
            playOrPause: {}, play: { plays += 1 }
        )
        reader.startSleepTimer(duration: .endOfBook)
        reader.sleepTimerService._expireForTesting()
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer {
            PhoneAnnouncer.schedule = schedule
            reader.sleepTimerService.stop()
            reader.close()
        }

        let said = VoiceOverAnnouncer.collectingAnnouncements {
            withExtendedLifetime(model) { reader.phoneHooks.restartSleepTimer?() }
        }

        XCTAssertEqual(said, [VoiceOverAnnouncement(message: "Timer restarted: End of book.", priority: .low)])
        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertEqual(plays, 1)
    }

    /// Where the system lets no audio start, as during a call, a locked iPhone's
    /// restart gesture is not heard, and the timer it restarts waits for the
    /// next Play (B131).
    func testTheRestartedTimerWaitsWhereNoAudioMayStart() {
        let reader = makeReader()
        reader.content = DocumentContent(
            title: "Notices", author: "", chapters: [Chapter(title: "One", text: "A single sentence.", headings: [])]
        )
        let model = PhoneReaderModel(currentReader: { reader }, readers: Empty().eraseToAnyPublisher(), playOrPause: {}, play: {})
        reader.phoneHooks.audioMayStart = { false }
        reader._whereAmIUtteranceRecorderForTesting = { XCTFail("Said without the audio session: \($0.speechString)") }
        let timer = reader.sleepTimerService
        timer.start(duration: .minutes(10), ownerID: reader.readerID, onExpire: {})
        defer {
            timer.stop()
            reader.close()
        }

        model.restartSleepTimerAloud(in: reader)

        XCTAssertTrue(timer.isActive)
        XCTAssertNil(timer._fireCountdownTimerForTesting(), "The timer runs over silence")
        XCTAssertFalse(reader.whereAmIWillPlayBook)
    }

    /// With the phone locked, the book's own voice says the timer words.
    /// The utterance is recorded here and the two effects are disabled.
    func testCancellingDuringTheLockedPhonesRestartWithdrawsPlay() {
        let reader = makeReader()
        defer { reader.close() }
        reader.content = DocumentContent(
            title: "Notices", author: "", chapters: [Chapter(title: "One", text: "A single sentence.")]
        )
        reader.soundEffectService = nil
        reader.phoneHooks.audioMayStart = { true }
        reader._afterWhereAmIEndSoundForTesting = { finish in finish() }
        var said: [String] = []
        reader._whereAmIUtteranceRecorderForTesting = { said.append($0.speechString) }
        let model = PhoneReaderModel(currentReader: { reader }, readers: Empty().eraseToAnyPublisher(), playOrPause: {}, play: {})
        reader.startSleepTimer(duration: .endOfBook)
        model.restartSleepTimerAloud(in: reader)
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(reader.whereAmIWillPlayBook)
        reader.cancelSleepTimer()
        XCTAssertFalse(reader.whereAmIWillPlayBook)
        reader.whereAmIAnnouncementFinished()
        XCTAssertFalse(reader.isPlaybackUnderWay)
    }

    /// Each test sends finish notices only to its own waiting farewells.
    private let center = NotificationCenter()

    /// Collect the actual announcement synchronously without posting to VoiceOver.
    /// Check its words independently of the app's joining rule.
    private func say(
        _ words: [String],
        expecting expected: String?,
        voiceOverRunning: Bool = true,
        atMost limit: TimeInterval = PhoneSleepTimerModel.longestWaitBeforePlaying,
        thenRun start: @escaping @MainActor () -> Void
    ) {
        let previous = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = previous }
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            PhoneSheetFarewell.say(
                words, thenRun: start, voiceOverRunning: voiceOverRunning,
                atMost: limit, notificationCenter: center
            )
        }
        let announcements = expected.map { [VoiceOverAnnouncement(message: $0, priority: .low)] } ?? []
        XCTAssertEqual(said, announcements, "Farewell for \(words)")
    }

    /// Send both fields of UIKit's finish notice, including when speech was cut off.
    private func postFinished(_ words: String, successful: Bool = true) {
        center.post(
            name: UIAccessibility.announcementDidFinishNotification,
            object: nil,
            userInfo: [
                UIAccessibility.announcementStringValueUserInfoKey: words,
                UIAccessibility.announcementWasSuccessfulUserInfoKey: successful
            ]
        )
    }

    /// A quick archive at launch keeps all three attempts through the
    /// landing. No queued sentence should arrive after a long suspension.
    func testLandingDoesNotSpendRetriesOrReleaseStaleResults() {
        var time = ContinuousClock.now
        var resume: AnnouncementResults.Work?
        var finish: (@MainActor (Bool) -> Void)?
        let queue = AnnouncementResults(
            now: { time }, reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { resume = $0 }
        )
        var posts: [String] = []
        queue.sceneBecameActive()
        queue.say("Archive finished.", post: { posts.append($0) })
        queue.say("Sorted.", post: { posts.append($0) })
        time = time.advanced(by: .milliseconds(2100))
        resume?()
        XCTAssertTrue(posts.isEmpty)
        time = time.advanced(by: .seconds(1))
        resume?()
        finish?(false)
        resume?()
        XCTAssertEqual(posts, ["Archive finished.", "Archive finished."])
        time = time.advanced(by: .seconds(3600))
        finish?(false)
        resume?()
        XCTAssertEqual(posts.count, 2)
    }

    /// Neither a key nor a switch to another app should use a retry.
    /// The result gets a fresh landing delay when the listener returns.
    func testInterruptedResultYieldsToNavigationAndReactivation() {
        var time = ContinuousClock.now
        var resume: AnnouncementResults.Work?
        var finish: (@MainActor (Bool) -> Void)?
        let queue = AnnouncementResults(
            now: { time }, reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { resume = $0 }
        )
        var posts: [String] = []
        queue.say("Saved.", post: { posts.append($0) })
        finish?(false)
        queue.listenerMoved()
        resume?()
        XCTAssertEqual(posts.count, 1)
        queue.sceneResigned()
        time = time.advanced(by: .seconds(5))
        resume?()
        resume = nil
        queue.sceneBecameActive()
        XCTAssertEqual(posts.count, 1)
        time = time.advanced(by: .seconds(4))
        resume?()
        XCTAssertEqual(posts, ["Saved.", "Saved."])
        finish?(true)
    }

    /// Drive the production observer with a private notification center,
    /// including an unrelated notice and a duplicate result. A second
    /// sentence can be interrupted without replaying the first.
    func testResultsWaitTheirTurnAndRetryOnlyTheUnheardSentence() {
        var resume: AnnouncementResults.Work?
        let queue = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { [center] words, done in
                PhoneAnnouncementWait.run(done, after: words, atMost: 60, notificationCenter: center)
                return true
            },
            settle: { resume = $0 }
        )
        let posts = VoiceOverAnnouncer.collectingAnnouncements {
            queue.say("Saved. Copy kept.")
            queue.say("Saved. Copy kept.")
            queue.say("Saved.")
            queue.say("Moved.")
            postFinished("Other.", successful: false)
            XCTAssertNil(resume)
            postFinished("Saved.")
            resume?()
            for _ in 1...3 {
                resume = nil
                postFinished("Copy kept.", successful: false)
                resume?()
            }
            postFinished("Moved.")
            postFinished("Moved.", successful: false)
            XCTAssertNil(resume)
        }
        XCTAssertEqual(posts.map(\.message), ["Saved.", "Copy kept.", "Copy kept.", "Copy kept.", "Moved."])
        XCTAssertTrue(posts.allSatisfy { $0.priority == .low })
    }

    /// Moving on invalidates contextual words. Play cancels a pending
    /// retry and suppresses a delayed result even before its first post.
    func testResultsRecheckContextAndPlaybackBeforePosting() {
        var playing = false
        var current = true
        var finish: (@MainActor (Bool) -> Void)?
        var resume: AnnouncementResults.Work?
        let queue = AnnouncementResults(
            reports: { true }, playing: { playing },
            wait: { _, done in finish = done; return true },
            settle: { resume = $0 }
        )
        let posts = VoiceOverAnnouncer.collectingAnnouncements {
            queue.say("Here.", isCurrent: { current })
            queue.say("Earlier.", isCurrent: { current })
            queue.say("Saved.")
            finish?(false)
            current = false
            resume?()
            finish?(false)
            playing = true
            resume?()
            finish = nil
            queue.say("One. Two.")
            XCTAssertNil(finish)
        }
        XCTAssertEqual(posts.map(\.message), ["Here.", "Saved."])
    }

    /// A jump's closing is consumed once. The result survives an
    /// interruption only while the listener is still at that place.
    func testClosingJumpStopsRetryingOnceTheReaderMoves() {
        let previous = PhoneAnnouncer.schedule
        let original = VoiceOverAnnouncer.results
        defer {
            VoiceOverAnnouncer.results = original
            PhoneAnnouncer.schedule = previous
        }
        let reader = makeReader()
        defer { reader.close() }
        let current = PhoneAnnouncer.atPlace(of: reader)
        var finish: (@MainActor (Bool) -> Void)?
        PhoneAnnouncer.schedule = { _, work in work() }
        VoiceOverAnnouncer.results = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { _, done in finish = done; return true },
            settle: { $0() }
        )
        let farewell = PhoneSheetFarewell()
        let words = "Jumped to page 12."
        let before = VoiceOverAnnouncer.recordedAnnouncements.count
        farewell.keep([words])
        farewell.sheetDidClose(whileCurrent: current)
        farewell.sheetDidClose(whileCurrent: current)
        let closed = expectation(description: "the closing delay elapsed")
        closed.assertForOverFulfill = false
        VoiceOverAnnouncer.afterSheetCloses { closed.fulfill() }
        wait(for: [closed], timeout: 10)
        finish?(false)
        reader.currentCharacterOffset += 1
        finish?(false)
        let posts = VoiceOverAnnouncer.recordedAnnouncements.dropFirst(before).filter { $0.message == words }
        XCTAssertEqual(posts.map(\.priority), [.low, .low])
    }

    /// Trimming, stops and the single separating space belong to the posted
    /// words. Neither a fragment nor a duplicate should start the book.
    func testTwoSentenceFarewellStartsBookWhenJoinedWordsFinishNotAtLimit() {
        let expected = "Timer set for 15 minutes. Sleep timer cancelled."
        var starts = 0
        say(["  Timer set for 15 minutes\n", "Sleep timer cancelled."], expecting: expected) { starts += 1 }
        XCTAssertEqual(starts, 0, "Started before the farewell ended")
        postFinished("Sleep timer cancelled.")
        XCTAssertEqual(starts, 0, "Started on the last sentence alone")
        postFinished(expected)
        XCTAssertEqual(starts, 1, "Missed the joined announcement")
        postFinished(expected)
        XCTAssertEqual(starts, 1, "Started again on a duplicate notice")
    }

    /// Cancel Timer can arrive before VoiceOver has finished saying the
    /// sheet's words. Even setting the same duration again leaves the old
    /// completion with no book to start (B414).
    func testCancellingDuringTheTimerAnnouncementLeavesTheBookPaused() {
        let reader = makeReader()
        defer {
            reader.sleepTimerService.stop()
            reader.close()
        }
        reader.content = DocumentContent(
            title: "Notices", author: "", chapters: [Chapter(title: "One", text: "A single sentence.", headings: [])]
        )
        let words = PhoneSleepTimerModel.setAnnouncement(.endOfBook)
        var plays = 0
        for replace in [false, true] {
            reader.startSleepTimer(duration: .endOfBook)
            let play = PhoneReaderModel.actionForCurrentTimer(in: reader) { plays += 1 }
            say([words], expecting: words, thenRun: play)
            reader.cancelSleepTimer()
            if replace { reader.startSleepTimer(duration: .endOfBook) }
            postFinished(words)
            XCTAssertEqual(plays, 0, "A cancelled timer started playback, replaced = \(replace)")
        }

        let play = PhoneReaderModel.actionForCurrentTimer(in: reader) { plays += 1 }
        say([words], expecting: words, thenRun: play)
        XCTAssertEqual(plays, 0)
        postFinished(words)
        XCTAssertEqual(plays, 1, "The replacement's own words finished")
    }

    /// A single nonempty message keeps its punctuation. Neither removed
    /// whitespace nor a trailing empty message belongs to the wait.
    func testOneSentenceFarewellStartsBookWhenItsWordsFinish() {
        let expected = "Timer set for 15 minutes"
        let padded = "  \(expected)  "
        for (input, other) in [([expected], "Something else."), ([padded], padded), ([expected, ""], "")] {
            var starts = 0
            say(input, expecting: expected) { starts += 1 }
            XCTAssertEqual(starts, 0, "Started before \(input) finished")
            postFinished(other)
            XCTAssertEqual(starts, 0, "Started on unrelated words for \(input)")
            postFinished(expected)
            XCTAssertEqual(starts, 1, "Missed the single announcement for \(input)")
        }
    }

    /// Without a report for the whole farewell, even a report for its final
    /// sentence leaves the timer responsible for starting the book once.
    func testFarewellWhoseWordsNeverFinishStartsBookAtTheLimit() async {
        let last = "Previous timer replaced."
        let expected = "Timer set for 15 minutes. Previous timer replaced."
        let limit: TimeInterval = 0.2
        var starts = 0
        let started = expectation(description: "the book started at the wait limit")
        started.assertForOverFulfill = false
        let began = ContinuousClock.now
        say(["Timer set for 15 minutes", last], expecting: expected, atMost: limit) {
            starts += 1
            XCTAssertFalse(Task.isCancelled, "The timer cancelled the task starting the book")
            XCTAssertGreaterThanOrEqual(ContinuousClock.now - began, .seconds(limit), "Started before the limit")
            started.fulfill()
        }
        XCTAssertEqual(starts, 0, "Started without a finish notice or a timeout")
        postFinished(last)
        XCTAssertEqual(starts, 0, "The last sentence ended the wait early")
        await fulfillment(of: [started], timeout: 10)
        XCTAssertEqual(starts, 1, "Expected one start at the wait limit")
        postFinished(expected)
        XCTAssertEqual(starts, 1, "A late finish notice started the book again")
    }

    /// A wait tells whether the words were said to their end, as VoiceOver's
    /// notice says: words of an import that were cut off are said again (B85).
    /// Words whose notice never comes are taken as said, at the limit, since
    /// they may have been.
    func testAWaitTellsWhetherTheWordsWereSaidWhole() async {
        let unreported = "Never reported."
        var told: [Bool] = []
        let ended = expectation(description: "every wait ended")
        ended.assertForOverFulfill = false
        ended.expectedFulfillmentCount = 3
        for words in ["Said whole.", "Cut off.", unreported] {
            PhoneAnnouncementWait.run(
                { isWhole in
                    told.append(isWhole)
                    ended.fulfill()
                },
                after: words, atMost: words == unreported ? 0.2 : 60, notificationCenter: center
            )
        }
        postFinished("Said whole.")
        postFinished("Cut off.", successful: false)
        XCTAssertEqual(told, [true, false])
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertEqual(told, [true, false, true])
    }

    /// A result that still waits behind a name as VoiceOver goes to another
    /// element is never said, and iOS tells so only as the next words are
    /// posted (B372). So it is said again a moment after the landing, and
    /// that late notice doesn't count for the second post. VoiceOver landing
    /// where it is tells nothing.
    func testAResultDroppedByALandingIsSaidAgain() async {
        let place = VoiceOverAnnouncer.place
        VoiceOverAnnouncer.place = { .element(ObjectIdentifier(UIButton.self)) }
        defer { VoiceOverAnnouncer.place = place }
        let words = "Bookmark added."
        var posts: [ContinuousClock.Instant] = []
        let again = expectation(description: "the result was posted a second time")
        let queue = AnnouncementResults(
            reports: { true }, playing: { false },
            wait: { [center] words, done in
                PhoneAnnouncementWait.run(done, after: words, atMost: 60, isPosted: true, notificationCenter: center)
                return true
            },
            settle: { $0() }
        )
        queue.say(words, post: { _ in
            posts.append(.now)
            if posts.count == 2 { again.fulfill() }
        })
        center.post(name: UIAccessibility.elementFocusedNotification, object: nil)
        try? await Task.sleep(for: .seconds(PhoneAnnouncementWait.noticeDelay + 0.3))
        XCTAssertEqual(posts.count, 1, "A landing where VoiceOver was already ended the wait")

        VoiceOverAnnouncer.place = { .element(ObjectIdentifier(UISlider.self)) }
        center.post(name: UIAccessibility.elementFocusedNotification, object: nil)
        let landed = ContinuousClock.now
        await fulfillment(of: [again], timeout: 10)
        XCTAssertGreaterThanOrEqual(posts[1] - landed, .seconds(PhoneAnnouncementWait.noticeDelay), "It didn't wait for iOS's notice")
        postFinished(words, successful: false)
        XCTAssertEqual(posts.count, 2, "The notice about the first post was taken for the second's")
        postFinished(words, successful: false)
        XCTAssertEqual(posts.count, 3, "The second post was cut off, and not said again")
        postFinished(words)
        XCTAssertFalse(queue.waitForResults {}, "The result was said, and still holds its place")
        XCTAssertEqual(posts.count, 3)
    }

    /// As the app posts another announcement behind a result, iOS tells at
    /// once that the result was not said, though VoiceOver goes on to say both
    /// (B372). So the result isn't said twice. The end of the last one tells of
    /// both: words that a landing cut off are said again.
    func testAResultIsNotSaidTwiceAsAnotherAnnouncementFollowsIt() {
        for isWhole in [true, false] {
            var posts: [String] = []
            let queue = AnnouncementResults(
                reports: { true }, playing: { false },
                wait: { [center] words, done in
                    PhoneAnnouncementWait.run(done, after: words, atMost: 60, isPosted: true, notificationCenter: center)
                    return true
                },
                settle: { $0() }
            )
            queue.say("Bookmark added.", post: { posts.append($0) })
            for follower in ["2 books left to import.", "1 book left to import."] {
                PhoneAnnouncementWait.follow(with: follower)
                postFinished("Bookmark added.", successful: false)
            }
            postFinished("2 books left to import.", successful: false)
            XCTAssertEqual(posts, ["Bookmark added."], "The result was said twice")
            XCTAssertTrue(queue.waitForResults {}, "The result gave up its place before it was said")
            postFinished("1 book left to import.", successful: isWhole)
            XCTAssertEqual(posts.count, isWhole ? 1 : 2)
            postFinished("Bookmark added.")
            XCTAssertFalse(queue.waitForResults {}, "The result was said, and still holds its place")
        }
    }

    /// As a sheet opens or closes, VoiceOver falls silent in the middle of a
    /// result, and iOS tells that the result was said (B372). VoiceOver is on
    /// nothing then, so the result is said again. Where VoiceOver was on
    /// nothing before the result too, iOS's word counts.
    func testAResultThatANewScreenCutsOffIsSaidAgain() {
        let (place, lookLater) = (VoiceOverAnnouncer.place, VoiceOverAnnouncer.lookLater)
        defer { (VoiceOverAnnouncer.place, VoiceOverAnnouncer.lookLater) = (place, lookLater) }
        VoiceOverAnnouncer.lookLater = { _, look in look() }
        for (start, expected) in [(VoiceOverAnnouncer.Place.element(ObjectIdentifier(UIButton.self)), 2), (.nowhere, 1)] {
            VoiceOverAnnouncer.place = { start }
            var posts = 0
            let queue = AnnouncementResults(
                reports: { true }, playing: { false },
                wait: { [center] words, done in
                    PhoneAnnouncementWait.run(done, after: words, atMost: 60, isPosted: true, notificationCenter: center)
                    return true
                },
                settle: { $0() }
            )
            queue.say("Bookmark added.", post: { _ in posts += 1 })
            XCTAssertEqual(posts, 1)
            VoiceOverAnnouncer.place = { .nowhere }
            postFinished("Bookmark added.")
            XCTAssertEqual(posts, expected, "VoiceOver was on \(start) as the result was posted")
            postFinished("Bookmark added.")
            XCTAssertEqual(posts, expected)
            XCTAssertFalse(queue.waitForResults {}, "The result was said, and still holds its place")
        }
    }

    /// A page of a navigation stack that comes in or goes cuts a result off as
    /// well, and iOS tells that it was said while VoiceOver is still on the old
    /// page (B372). The result is said again: if another page is there by then,
    /// or is on its way, and also if the result was posted as one was on its
    /// way. With the same page in front it was said, as where no window tells.
    func testAResultThatANewPageCutsOffIsSaidAgain() {
        let (place, pageInFront) = (VoiceOverAnnouncer.place, VoiceOverAnnouncer.pageInFront)
        defer { (VoiceOverAnnouncer.place, VoiceOverAnnouncer.pageInFront) = (place, pageInFront) }
        VoiceOverAnnouncer.place = { .element(ObjectIdentifier(UIButton.self)) }
        let library = VoiceOverAnnouncer.Page.atRest(ObjectIdentifier(UITableView.self))
        let reader = VoiceOverAnnouncer.Page.atRest(ObjectIdentifier(UITextView.self))
        let tries: [(before: VoiceOverAnnouncer.Page, after: VoiceOverAnnouncer.Page, expected: Int)] = [
            (library, reader, 2), (library, .changing, 2), (.changing, reader, 2), (.changing, .changing, 2),
            (library, library, 1), (.unknown, .unknown, 1),
        ]
        for (before, after, expected) in tries {
            VoiceOverAnnouncer.pageInFront = { before }
            var posts = 0, sayAgain: (@MainActor () -> Void)?
            let queue = AnnouncementResults(
                reports: { true }, playing: { false },
                wait: { [center] words, done in
                    PhoneAnnouncementWait.run(done, after: words, atMost: 60, isPosted: true, notificationCenter: center)
                    return true
                },
                settle: { sayAgain = $0 }
            )
            queue.say("Bookmark added.", post: { _ in posts += 1 })
            VoiceOverAnnouncer.pageInFront = { after }
            postFinished("Bookmark added.")
            XCTAssertEqual(sayAgain != nil, expected == 2, "before: \(before), after: \(after)")
            // By the time it is said again the new page has come to rest.
            VoiceOverAnnouncer.pageInFront = { reader }
            sayAgain?()
            XCTAssertEqual(posts, expected)
            postFinished("Bookmark added.")
            XCTAssertEqual(posts, expected)
            XCTAssertFalse(queue.waitForResults {}, "The result was said, and still holds its place")
        }
    }

    /// No page is in front for as long as one of SwiftUI's navigation stack
    /// comes in or goes. Then it is another one, and after Back the first again.
    func testThePageInFrontIsTheStacksLastOne() throws {
        /// A stack whose pages a test chooses, and the page that came last.
        final class Pages: ObservableObject {
            @Published var shown: [Int] = []
            var arrived: Int?
        }
        /// The stack: page 0, and one for each number.
        struct Stack: View {
            @ObservedObject var pages: Pages
            var body: some View {
                NavigationStack(path: $pages.shown) {
                    page(0).navigationDestination(for: Int.self, destination: page)
                }
            }
            /// A page, which tells of its arrival. SwiftUI doesn't always tell of page 0 after Back.
            func page(_ number: Int) -> some View {
                Text(verbatim: "Berth \(number)").onAppear { pages.arrived = number }
            }
        }
        let pages = Pages(), windows = PhoneTestWindows()
        defer { windows.closeAll() }
        _ = try windows.show(Stack(pages: pages), isKey: true)
        // A page chosen before the stack is on the screen comes with it, and nothing moves. SwiftUI tells of page 0 before it is there. So the
        // first page proves nothing, and has a second to come to rest, twice as long as a page takes.
        pages.shown = [1]
        XCTAssertTrue(runMainLoop(for: 10) { pages.arrived == 1 }, "The stack never came")
        _ = runMainLoop(for: 1) { false }
        var inFront = [VoiceOverLanding.pageInFront()]
        for shown in [[], [2], []] {
            pages.shown = shown
            XCTAssertTrue(runMainLoop(for: 10) { VoiceOverLanding.pageInFront() == .changing }, "Nothing told of the page: \(shown)")
            XCTAssertTrue(runMainLoop(for: 10) { VoiceOverLanding.pageInFront() != .changing }, "The page never came to rest: \(shown)")
            inFront.append(VoiceOverLanding.pageInFront())
        }
        XCTAssertEqual(inFront[1], inFront[3], "After Back another page than the first was in front")
        XCTAssertNotEqual(inFront[0], inFront[1])
        XCTAssertNotEqual(inFront[1], inFront[2])
    }

    /// A sheet's farewell is posted a moment after its wait begins. Until
    /// then VoiceOver may land as the sheet closes, which says nothing about
    /// words that weren't posted yet.
    func testALandingBeforeTheWordsArePostedEndsNoWait() async throws {
        let place = VoiceOverAnnouncer.place
        VoiceOverAnnouncer.place = { .element(ObjectIdentifier(UIButton.self)) }
        defer { VoiceOverAnnouncer.place = place }
        var starts = 0
        say(["Timer set."], expecting: "Timer set.") { starts += 1 }
        VoiceOverAnnouncer.place = { .element(ObjectIdentifier(UISlider.self)) }
        center.post(name: UIAccessibility.elementFocusedNotification, object: nil)
        try await Task.sleep(for: .seconds(PhoneAnnouncementWait.noticeDelay + 0.3))
        XCTAssertEqual(starts, 0, "The book started before the words were said")
        postFinished("Timer set.")
        XCTAssertEqual(starts, 1)
    }

    /// Empty input and an all-blank list both skip the announcement and wait.
    func testBlankFarewellStartsBookAtOnceWithoutWaiting() {
        for input in [[], ["", "   "]] {
            var starts = 0
            say(input, expecting: nil) { starts += 1 }
            XCTAssertEqual(starts, 1, "Waited for unposted words in \(input)")
        }
    }

    /// The same farewell needs no wait with VoiceOver off. With it on, a
    /// matching interruption ends the wait even though speech did not finish.
    func testFarewellStartsBookAtOnceWhenVoiceOverIsOff() {
        let input = ["Timer set for 15 minutes", "Previous timer replaced."]
        let expected = "Timer set for 15 minutes. Previous timer replaced."
        for running in [false, true] {
            var starts = 0
            say(input, expecting: expected, voiceOverRunning: running) { starts += 1 }
            XCTAssertEqual(starts, running ? 0 : 1, "Wrong initial count with VoiceOver running = \(running)")
            postFinished(expected, successful: false)
            XCTAssertEqual(starts, 1, "Wrong count after interruption with VoiceOver running = \(running)")
        }
    }
}
