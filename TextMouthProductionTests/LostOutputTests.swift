import AVFoundation
import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Headphones or a Bluetooth speaker that leave keep every book quiet that
/// waits to play, on the iPhone and on the Mac (B508): only a Play pressed
/// since is heard. So does a recording that starts (B513). A cancelled sleep
/// timer takes back its own Play alone (B414). The readers are real; the
/// voice, the outputs and the other book are stand-ins, so nothing sounds.
@MainActor
final class LostOutputTests: XCTestCase {
    /// What the book is heard through, and the other book that is open.
    private let outputs = Outputs()

    // MARK: - In Any Order

    /// Plays, pauses, words in the book's voice, timers, another book opened
    /// over this one, and headphones that come and go, in random orders: after
    /// each, the book plays, or will, exactly when its listener expects it.
    func testOnlyAPlayWantedSinceTheHeadphonesLeftIsHeard() throws {
        try checkRandomOrders(waitingForItsSpeech: false)
    }

    /// The same for a book whose long chapter waits for its speech.
    func testABookThatWaitsForItsSpeechIsHeardOnlyWhenWanted() throws {
        try checkRandomOrders(waitingForItsSpeech: true)
    }

    /// Does 150 random orders of 20 acts to a reader and to its `Listener`,
    /// who must agree after each act.
    private func checkRandomOrders(waitingForItsSpeech: Bool) throws {
        // Each Play asks the system for a voice: never in a loop on a Mac in use.
        try TestMachine.skipUnlessGitHubRunner("Plays a silent book hundreds of times")
        let reader = try makeReader(waitingForItsSpeech: waitingForItsSpeech)
        let phone = PhoneReaderModel(currentReader: { reader }, readers: Empty().eraseToAnyPublisher(), playOrPause: {})
        // The restart on a locked iPhone needs a timer set before.
        reader.startSleepTimer(duration: .endOfBook)
        var quietedBehindAnother = 0
        for seed in UInt64(1)...150 {
            startAfresh(reader)
            var generator = SeededGenerator(state: seed)
            var listener = Listener()
            var acts: [Act] = []
            for _ in 0..<20 {
                guard let act = Act.chances.randomElement(using: &generator) else { continue }
                acts.append(act)
                if act == .headphonesLeave, outputs.hasHeadphones, listener.expectsTheBook,
                   outputs.media.activeOwnerID != reader.readerID {
                    quietedBehindAnother += 1
                }
                perform(act, on: reader, and: phone)
                listener.live(through: act)
                guard reader.playsOrWillPlayOn == listener.expectsTheBook,
                      reader.isWhereAmISpeaking == listener.hearsWords else {
                    return XCTFail(
                        "seed \(seed), after \(acts): plays=\(reader.playsOrWillPlayOn) "
                            + "speaks=\(reader.isWhereAmISpeaking), but the listener expects \(listener)"
                    )
                }
            }
        }
        // 22 orders for a book that speaks, and 13 for one that waits.
        XCTAssertGreaterThan(quietedBehindAnother, 5, "Too few headphones left a book that waited behind another")
    }

    // MARK: - Plays That Wait Outside the Reader

    /// What takes back each Play that waits outside the reader: the
    /// headphones leave, or a recording starts, which no book may begin into.
    private enum Quieting: CaseIterable { case headphonesLeave, recordingStarts }

    /// The book a finished one goes on to still loads as the headphones leave,
    /// or as a recording starts. It opens, and waits for Play.
    func testANextBookThatLoadsWaitsForPlay() throws {
        let requests = ReaderAutoplayRequests()
        let reader = try makeReader(requests: requests)
        for cause in Quieting.allCases {
            let next = UUID()
            requests.request(for: next, from: reader.book.id)
            outputs.quiet(by: cause)
            XCTAssertFalse(requests.hasRequest(for: next), "\(cause)")
            outputs.headphonesReturn()
        }
    }

    /// "Starting" was said, and the headphones left, or a recording started,
    /// before the next book was asked for. Nothing opens, and the finished
    /// book's Play goes on again.
    func testANextBookNotYetAskedForIsNotStarted() throws {
        let reader = try makeReader()
        for cause in Quieting.allCases {
            var asked = 0
            reader.handOverToNextBook(to: UUID(), titled: "Lock Keepers") { asked += 1 }
            XCTAssertEqual(reader.nextBookHandOver?.isPendingAsk, true, "\(cause)")
            outputs.quiet(by: cause)
            XCTAssertEqual(reader.nextBookHandOver?.isUnderWay, false, "\(cause)")
            letTheMainQueueRun(for: reader.nextBookDelay + 0.1)
            XCTAssertEqual(asked, 0, "\(cause)")
            outputs.headphonesReturn()
        }
    }

    /// The listener moved on to a book as the headphones left, or as a
    /// recording started: it opens all the same, and doesn't play. Otherwise
    /// it plays.
    func testABookMovedToOpensInSilence() throws {
        let center = NotificationCenter()
        let requests = ReaderAutoplayRequests()
        let reader = try makeReader(requests: requests, center: center)
        var asks: [Notification.Name] = []
        let watches = [Notification.Name.continueToNextBook, .openBookWindow].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in
                MainActor.assumeIsolated { asks.append(name) }
            }
        }
        defer { watches.forEach(center.removeObserver) }
        for cause in [nil] + Quieting.allCases.map(Optional.some) {
            asks = []
            let next = UUID()
            reader.announceMove(
                to: next, titled: "Lock Keepers", start: BookMoveStart(wasPlaying: true), through: .folder
            )
            if let cause { outputs.quiet(by: cause) }
            letTheMainQueueRun(for: reader.nextBookDelay + 0.1)
            XCTAssertEqual(asks, [cause == nil ? .continueToNextBook : .openBookWindow], "\(String(describing: cause))")
            XCTAssertEqual(requests.hasRequest(for: next), cause == nil, "\(String(describing: cause))")
            outputs.headphonesReturn()
        }
    }

    /// A finished episode waits for the next one's download, which goes on,
    /// but no longer starts it. One that was only to open still does.
    func testAnEpisodeStillDownloadingIsNotStarted() throws {
        let reader = try makeReader()
        for cause in Quieting.allCases {
            for plays in [true, false] {
                reader.nextEpisodeWait = AnyCancellable {}
                reader.episodeWaitPlays = plays
                outputs.quiet(by: cause)
                XCTAssertEqual(reader.nextEpisodeWait == nil, plays, "\(cause)")
                outputs.headphonesReturn()
            }
        }
    }

    /// VoiceOver says "Timer set for 30 minutes." and the book waits for the
    /// end of it. The timer stays, and its time stands still until Play.
    func testABookThatWaitsForTheTimersWordsStaysQuiet() throws {
        let reader = try makeReader()
        reader.startSleepTimer(duration: .minutes(30))
        var plays = 0
        let wordsEnd = PhoneReaderModel.actionForCurrentTimer(in: reader) { plays += 1 }
        wordsEnd()
        XCTAssertEqual(plays, 1)
        XCTAssertNotNil(reader.sleepTimerService._fireCountdownTimerForTesting())
        outputs.headphonesLeave()
        wordsEnd()
        outputs.headphonesReturn()
        wordsEnd()
        XCTAssertEqual(plays, 1, "The words ended, and the book began on the speaker")
        XCTAssertTrue(reader.sleepTimerService.isActive)
        XCTAssertNil(reader.sleepTimerService._fireCountdownTimerForTesting(), "The timer runs over the silence")
    }

    // MARK: - The Listener

    /// What a listener does, and what happens around them.
    private enum Act: CaseIterable {
        case play, pause, playPause, whereAmI, wordsEnd
        case setTimer, restartTimerOnTheLockedPhone, cancelTimer
        case headphonesLeave, headphonesReturn, openAnotherBook, returnToTheBook

        /// Words, another book and lost headphones come more often than the rest.
        static let chances = allCases + [.whereAmI, .restartTimerOnTheLockedPhone, .setTimer, .cancelTimer]
            + [.openAnotherBook, .openAnotherBook, .headphonesLeave, .headphonesLeave, .headphonesReturn]
    }

    /// What they expect to hear.
    private struct Listener {
        /// The book plays, or will once the words are over.
        private(set) var expectsTheBook = false
        /// Words are said in the book's voice.
        private(set) var hearsWords = false
        /// Nobody but the sleep timer asked for the book, while words were said.
        private var onlyTheTimerAsked = false
        /// The book is heard by nobody else.
        private var hasHeadphones = true

        /// Changes what is expected as `act` is done.
        mutating func live(through act: Act) {
            switch act {
            case .play:
                expectsTheBook = true
                onlyTheTimerAsked = false
            case .pause:
                wantQuiet()
            case .playPause:
                // Over the words it ends them, and the book stays quiet.
                if hearsWords || expectsTheBook { wantQuiet() } else { expectsTheBook = true }
            case .whereAmI:
                // A second press ends the words, as they end by themselves.
                if hearsWords { wordsEnd() } else { hearsWords = true }
            case .wordsEnd:
                wordsEnd()
            case .setTimer:
                if !expectsTheBook { onlyTheTimerAsked = hearsWords }
                expectsTheBook = true
            case .restartTimerOnTheLockedPhone:
                if !expectsTheBook { onlyTheTimerAsked = true }
                expectsTheBook = true
                hearsWords = true
            case .cancelTimer:
                if onlyTheTimerAsked { expectsTheBook = false }
                onlyTheTimerAsked = false
            case .headphonesLeave:
                if hasHeadphones, expectsTheBook { wantQuiet() }
                hasHeadphones = false
            case .headphonesReturn:
                hasHeadphones = true
            case .openAnotherBook, .returnToTheBook:
                break
            }
        }

        /// The words are over: a book that waited for them plays, whoever asked.
        private mutating func wordsEnd() {
            hearsWords = false
            onlyTheTimerAsked = false
        }

        /// Nothing is to be heard until the next Play.
        private mutating func wantQuiet() {
            expectsTheBook = false
            wordsEnd()
        }
    }

    /// Does `act` to `reader`, and on the iPhone's reader screen, `phone`.
    private func perform(_ act: Act, on reader: ReaderViewModel, and phone: PhoneReaderModel) {
        switch act {
        case .play: reader.playOrResume()
        case .pause: reader.pause()
        case .playPause: reader.togglePlayPause()
        case .whereAmI: reader.whereAmI()
        case .wordsEnd: if reader.isWhereAmISpeaking { reader.whereAmIAnnouncementFinished() }
        case .setTimer: reader.startSleepTimer(duration: .endOfBook, startPlaybackIfNeeded: true)
        case .restartTimerOnTheLockedPhone: phone.restartSleepTimerAloud(in: reader)
        case .cancelTimer: reader.cancelSleepTimer()
        case .headphonesLeave: outputs.headphonesLeave()
        case .headphonesReturn: outputs.headphonesReturn()
        case .openAnotherBook: outputs.openAnotherBook()
        case .returnToTheBook: reader.nowPlayingService.focus()
        }
    }

    /// Nothing plays, no timer runs, and the headphones are on.
    private func startAfresh(_ reader: ReaderViewModel) {
        reader.pause()
        reader.cancelSleepTimer()
        outputs.headphonesReturn()
        reader.nowPlayingService.focus()
    }

    // MARK: - The Stand-ins

    /// Headphones and a speaker of the test's own, the coordinator that hears
    /// of them, and another book open in it, which never plays.
    @MainActor
    private final class Outputs {
        private static let headphones: AudioDeviceID = 41
        private static let speaker: AudioDeviceID = 73

        /// What the coordinator reads through its providers.
        @MainActor
        private final class Connected {
            var headphones = true
        }

        let media: NowPlayingService
        private let connected: Connected
        private let anotherBook = UUID()
        #if os(iOS)
        /// The rules the iPhone's audio session asks for each event.
        private var policy = PhoneAudioEventPolicy()
        #endif
        /// Whether the headphones are on.
        var hasHeadphones: Bool { connected.headphones }

        /// The headphones are on, and the other book is open and paused.
        init() {
            let connected = Connected()
            self.connected = connected
            media = NowPlayingService(
                installsSystemIntegrations: false,
                diagnosticSink: { _ in },
                defaultOutputDevice: { connected.headphones ? Outputs.headphones : Outputs.speaker },
                audioDeviceIDs: { connected.headphones ? [Outputs.headphones, Outputs.speaker] : [Outputs.speaker] },
                isBluetoothDevice: { $0 == Outputs.headphones },
                systemNowPlaying: { _ in }
            )
            media.setup(
                ownerID: anotherBook, onPlay: {}, onPause: {}, onAudioRouteInvalidated: {}, onAudioRouteChangePause: {},
                onTogglePlayPause: {}, onSkipForward: {}, onSkipBackward: {}, isCurrentlyPlaying: { false }
            )
            #if os(macOS)
            media.refreshPreviousDeviceInfo()
            #endif
        }

        /// The headphones go, and the speaker is what is left.
        func headphonesLeave() { connect(false) }

        /// The headphones are put on again.
        func headphonesReturn() { connect(true) }

        /// What takes back every Play that waits happens, `cause`. No book
        /// plays, so a recording has none to say that it paused.
        func quiet(by cause: Quieting) {
            switch cause {
            case .headphonesLeave: headphonesLeave()
            case .recordingStarts: XCTAssertEqual(media.pauseEveryPlayingReader(), 0)
            }
        }

        /// The other book's window or screen comes to the front, paused.
        func openAnotherBook() { media.focus(ownerID: anotherBook) }

        /// Tells the coordinator of a change as each system does.
        private func connect(_ headphones: Bool) {
            guard connected.headphones != headphones else { return }
            connected.headphones = headphones
            #if os(iOS)
            let event = PhoneAudioEvent.routeChanged(headphones ? .newDeviceAvailable : .oldDeviceUnavailable)
            media.perform(media.phoneAudioResponse(to: event, using: &policy, isFadingToSleep: false))
            #else
            media.handleDefaultOutputChange()
            #endif
        }
    }

    /// Renders nothing, so that no Play reaches the system's speech.
    private final class NoRenders: SpeechRenderScheduling {
        func render(
            _ request: SpeechRenderRequest,
            engine: AudioEngineService,
            shouldStart: @escaping @MainActor @Sendable () -> Bool,
            completion: @escaping @MainActor @Sendable (Bool) -> Void
        ) {}
    }

    /// A loaded, silent reader in front, closed as the test ends.
    ///
    /// - Parameter waitingForItsSpeech: Whether each Play waits for a long
    ///   chapter's speech, which never comes, instead of speaking at once.
    private func makeReader(
        waitingForItsSpeech: Bool = false,
        requests: ReaderAutoplayRequests = ReaderAutoplayRequests(),
        center: NotificationCenter = NotificationCenter()
    ) throws -> ReaderViewModel {
        let shelf = try LibraryIndexSandbox.capture()
        let announcements = AnnouncementCapture()
        let defaults = makeSandboxedPreferences("lost-output")
        let book = Book(
            title: "Barge Days", format: .txt,
            filePath: TextMouthPaths.root.appendingPathComponent("missing-\(UUID().uuidString).txt").path,
            md5Hash: UUID().uuidString
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library,
            settingsViewModel: SettingsViewModel(
                notificationCenter: center, initializeServices: false, userDefaults: defaults
            ),
            autoplayRequests: requests, notificationCenter: center, renderScheduler: NoRenders(),
            nowPlaying: outputs.media,
            sleepTimer: SleepTimerService(userDefaults: defaults, registry: SleepTimerRegistry()),
            nextBookDelay: 0.05
        )
        reader.silenceSpeechForTesting()
        reader.soundEffectService = nil
        // The end sound has passed as soon as the words are over.
        reader._afterWhereAmIEndSoundForTesting = { $0() }
        #if os(iOS)
        reader.phoneHooks.audioMayStart = { true }
        #endif
        let stats = reader.readingStatsService
        let previous = stats.stats
        addTeardownBlock { @MainActor in
            reader.close()
            announcements.stop()
            stats.endSession(bookID: book.id)
            stats.stats = previous
            stats.save()
            shelf.restore()
        }
        // The load finds no file; the book's words are given after it.
        XCTAssertTrue(eventually(within: 10) { !reader.isLoading })
        let sentence = "The barge lay below the lock all morning. "
        // Well past the length up to which Play prepares a chapter at once.
        let length = waitingForItsSpeech ? SpeechRenderCoordinator.maximumTextLength / sentence.count + 100 : 20
        let chapter = Chapter(title: "One", text: String(repeating: sentence, count: length))
        reader.content = DocumentContent(title: book.title, author: "", chapters: [chapter])
        reader.errorMessage = nil
        if waitingForItsSpeech {
            let inputs = try XCTUnwrap(reader.speechInputs(forChapterAt: 0))
            XCTAssertTrue(inputs.isLong)
            XCTAssertTrue(reader.chapterSpeechCache.beginPreparingInBackground(inputs))
        }
        reader.nowPlayingService.focus()
        return reader
    }
}
