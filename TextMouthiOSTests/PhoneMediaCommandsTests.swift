import XCTest
@testable import TextMouth

/// What the iPhone's lock screen, headphones, and AirPods are offered, as the
/// Now Playing coordinator decides it with the readers it has. The coordinator
/// is the test's own and touches no command of the system's.
@MainActor
final class PhoneMediaCommandsTests: XCTestCase {
    /// Whether the test's audio editor is open.
    private var editorIsOpen = false

    // MARK: - Interruption ownership (B481)

    /// Two silent readers and the app's media routing. Each Play records
    /// its destination, including a second Play for an already playing book.
    @MainActor
    private final class Call {
        /// Keep accepted commands until the test chooses to deliver them.
        var commands: [@MainActor @Sendable () -> Void] = []
        lazy var media = NowPlayingService(
            installsSystemIntegrations: false, diagnosticSink: { _ in },
            now: { Date(timeIntervalSinceReferenceDate: 100) },
            scheduleRemoteCommandAction: { [weak self] in self?.commands.append($0) }
        )
        let first = UUID()
        let second = UUID()
        var policy = PhoneAudioEventPolicy()
        var playing: UUID?
        var plays: [UUID] = []
        var pauses: [UUID] = []
        /// What happens inside the next pause of a reader, once.
        var insideNextPause: (() -> Void)?
        /// Whether a Play that is heard makes the session active, as the app's does, which ends an interruption.
        var activates = false
        /// Whether the call keeps the audio: no Play is heard before its end.
        var keepsAudio = false

        /// A book waiting for speech counts as playing even before it
        /// tells Now Playing that playback started.
        init(waitingForSpeech: Bool = false) {
            media.onListenerPause = { [weak self] in self?.policy.listenerPaused() }
            open(first)
            playing = first
            if !waitingForSpeech {
                media.updateNowPlayingInfo(ownerID: first, title: "First", author: "", isPlaying: true)
            }
        }

        /// Opening a reader gives it focus without asking it to play.
        func open(_ id: UUID) {
            media.setup(
                ownerID: id,
                onPlay: { [weak self] in
                    guard let self, !(self.keepsAudio && self.policy.isInterrupted) else { return }
                    self.plays.append(id)
                    self.playing = id
                    if self.activates { self.policy.activationSucceeded() }
                },
                onPause: { [weak self] in
                    self?.pauses.append(id)
                    self?.playing = nil
                    let inside = self?.insideNextPause
                    self?.insideNextPause = nil
                    inside?()
                },
                onAudioRouteInvalidated: {}, onAudioRouteChangePause: {},
                onTogglePlayPause: {}, onSkipForward: {}, onSkipBackward: {},
                isCurrentlyPlaying: { [weak self] in self?.playing == id },
                bluetoothMonitoring: false
            )
            media.focus(ownerID: id)
        }

        /// Send a system event through both the policy and the reader
        /// callbacks without installing any audio session observers.
        func send(_ event: PhoneAudioEvent) {
            let response = media.phoneAudioResponse(to: event, using: &policy, isFadingToSleep: false)
            media.perform(response)
        }
    }

    /// A call that interrupts the book heard behind another book can
    /// still resume it. The on-screen reader did not play.
    func testACallResumesOnlyTheBookItPaused() {
        let call = Call()
        call.open(call.second)
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertNil(call.playing)
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.plays, [call.first])
    }

    /// Opening a new book during the interruption leaves both quiet.
    /// An explicit Play still reaches the newly opened book.
    func testSwitchingBooksDuringACallWaitsForPlay() {
        let call = Call()
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertNil(call.playing)
        call.open(call.second)
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.plays, [])
        XCTAssertEqual(call.media.dispatchNow(.play, isSuppressed: false), .success)
        XCTAssertEqual(call.plays, [call.second])
    }

    /// An end that arrives after the listener has started and paused
    /// another book must not replay it.
    func testPlayAndPauseOfAnotherBookDuringACallStand() {
        let call = Call()
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        call.open(call.second)
        XCTAssertEqual(call.media.dispatchNow(.play, isSuppressed: false), .success)
        XCTAssertEqual(call.playing, call.second)
        XCTAssertEqual(call.media.dispatchNow(.pause, isSuppressed: false), .success)
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertNil(call.playing)
        XCTAssertEqual(call.plays, [call.second])
    }

    /// Neither returning to the first reader nor still having its focus
    /// after Pause or Release Media Controls renews automatic resume.
    func testListenerChoicesDuringACallCancelResume() {
        let choices: [(String, (Call) -> Void)] = [
            ("switch and return", { call in
                call.open(call.second)
                call.media.focus(ownerID: call.first)
            }),
            ("remote Pause", { call in
                XCTAssertEqual(call.media.dispatchNow(.pause, isSuppressed: false), .success)
            }),
            ("release controls", { call in call.media.clearNowPlaying(ownerID: call.first) })
        ]
        for (choice, act) in choices {
            let call = Call()
            call.send(.interruptionBegan(becauseRouteDisconnected: false))
            act(call)
            XCTAssertTrue(call.policy.isInterrupted, choice)
            call.send(.interruptionEnded(shouldResume: true))
            XCTAssertEqual(call.plays, [], choice)
        }
    }

    /// A pending play in the background has no claim on the focused
    /// reader. A call cancels the wait without starting the silent book.
    func testWaitingForSpeechDoesNotLendResumeToAnotherReader() {
        let call = Call(waitingForSpeech: true)
        call.open(call.second)
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertNil(call.playing)
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.plays, [])
    }

    /// B489: an accepted Pause already tells the call's end to stay quiet.
    /// Its reader callback still waits for the scheduled turn.
    func testPauseAcceptedBeforeTheCallEndsPreventsResumeBeforeDelivery() throws {
        let call = Call()
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        let deliver = try XCTUnwrap(call.commands.first)
        XCTAssertEqual(call.pauses, [call.first], "Only the interruption has paused the reader so far")
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.plays, [], "The call ended before the queued Pause arrived")
        deliver()
        XCTAssertEqual(call.pauses, [call.first, call.first])
        XCTAssertNil(call.playing)
    }

    /// A Pause accepted for the interrupted book must never be redirected
    /// to another book started before its deferred delivery.
    func testDeferredPauseDuringACallLeavesANewerReaderAlone() throws {
        let call = Call()
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        let deliver = try XCTUnwrap(call.commands.first)
        call.open(call.second)
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.media.dispatchNow(.play, isSuppressed: false), .success)
        deliver()
        XCTAssertEqual(call.pauses, [call.first], "Only the interruption should have paused a reader")
        XCTAssertEqual(call.plays, [call.second])
        XCTAssertEqual(call.playing, call.second)
    }

    /// B497: the Pause that completes the timer gesture belongs only to
    /// the timer, whether the call ends before or after command delivery.
    func testTimerGesturePauseLetsTheInterruptedReaderResume() throws {
        for endBeforeDelivery in [false, true] {
            let call = Call()
            call.media.updateGestureSettings(enabled: true, pattern: "pause", window: 2)
            call.send(.interruptionBegan(becauseRouteDisconnected: false))
            XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
            let deliver = try XCTUnwrap(call.commands.first)
            if endBeforeDelivery { call.send(.interruptionEnded(shouldResume: true)) }
            XCTAssertEqual(call.plays, [])
            deliver()
            if !endBeforeDelivery { call.send(.interruptionEnded(shouldResume: true)) }
            XCTAssertEqual(call.pauses, [call.first], "Only the interruption paused the reader")
            XCTAssertEqual(call.plays, [call.first])
        }
    }

    /// The first Pause ends a gesture. A second Pause in the same burst
    /// still asks to stay quiet. Nothing should start between the two.
    func testRealPauseQueuedBehindATimerGesturePreventsResume() {
        let call = Call()
        call.media.updateGestureSettings(enabled: true, pattern: "skipForward,pause", window: 2)
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        XCTAssertEqual(call.media.acceptRemoteCommand(.skipForward), .success)
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        call.send(.interruptionEnded(shouldResume: true))
        for deliver in call.commands { deliver() }
        XCTAssertEqual(call.pauses, [call.first, call.first])
        XCTAssertEqual(call.plays, [])
    }

    /// After the call ends, the queued gesture must still respect a
    /// listener opening an editor, switching books, or losing the route.
    func testTimerGestureCannotRestoreWithdrawnResume() throws {
        let changes: [(String, (Call) -> Void)] = [
            ("editor", { $0.media.cancelInterruptionResume() }),
            ("book", { $0.open($0.second) }),
            ("route", { $0.send(.routeChanged(.oldDeviceUnavailable)) }),
            ("another call", { $0.send(.interruptionBegan(becauseRouteDisconnected: false)) })
        ]
        for (change, act) in changes {
            let call = Call()
            call.media.updateGestureSettings(enabled: true, pattern: "pause", window: 2)
            call.send(.interruptionBegan(becauseRouteDisconnected: false))
            XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
            let deliver = try XCTUnwrap(call.commands.first)
            call.send(.interruptionEnded(shouldResume: true))
            act(call)
            deliver()
            XCTAssertEqual(call.plays, [], change)
        }
    }

    /// A Pause pressed just as a call comes is thrown away with the commands
    /// in line, since the call has paused the book. It still asks for quiet:
    /// the end of the call plays nothing.
    func testAPausePressedAsACallComesKeepsTheBookQuiet() {
        let call = Call()
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        call.send(.interruptionBegan(becauseRouteDisconnected: false))
        for deliver in call.commands { deliver() }
        call.send(.interruptionEnded(shouldResume: true))
        XCTAssertEqual(call.plays, [])
        XCTAssertNil(call.playing)
    }

    /// What a listener expects, whatever the order of calls, presses, books,
    /// and the editor: the end of a call plays on only the book that the
    /// call stopped, and only if nothing has asked for quiet or for another
    /// book since. Presses wait in line, as the app's do; those in line as
    /// the books or the audio change hands are thrown away, and a Pause among
    /// them still asks for quiet.
    private struct Expected {
        /// Finds the timer's gesture, whose last press does nothing else.
        let gesture = MediaGestureDetector()
        /// The book that is heard.
        var playing: UUID?
        /// The book that Play reaches.
        var shown: UUID
        /// The book that a call stopped, while the call's end may play it on.
        var stopped: UUID?
        /// Whether the call has ended and waits for the Pauses in line.
        var endWaits = false
        /// Whether a call keeps the audio, so that no Play is heard.
        var isKept = false
        /// The presses in line, nil for one thrown away.
        var presses: [RemoteMediaCommandRequest?] = []

        /// Nothing plays on after the call.
        mutating func stayQuiet() {
            stopped = nil
            endWaits = false
        }

        /// The books or the audio change hands.
        mutating func throwPressesAway() {
            if presses.contains(.pause) { stayQuiet() }
            presses = presses.map { _ in nil }
        }

        /// The listener goes to `book`; the one that plays goes on behind it.
        mutating func open(_ book: UUID) {
            guard book != shown else { return }
            stayQuiet()
            throwPressesAway()
            shown = book
        }

        /// An editor opens, which pauses what plays until Play.
        mutating func openEditor() {
            stayQuiet()
            guard let playing else { return }
            throwPressesAway()
            shown = playing
            self.playing = nil
        }

        /// A call comes, and stops what plays. The end of one before it that still waits is no end any more.
        mutating func callBegins(keepingAudio: Bool) {
            if endWaits { stayQuiet() }
            isKept = keepingAudio
            guard let playing else { return }
            (stopped, shown) = (playing, playing)
            self.playing = nil
            throwPressesAway()
        }

        /// The call ends, and the system says whether to play on.
        mutating func callEnds(playingOn: Bool) {
            isKept = false
            guard playingOn, playing == nil else { return stayQuiet() }
            endWaits = stopped != nil
            goOnIfNothingWaits()
            if playing != nil { throwPressesAway() }
        }

        /// Plays the stopped book on once no Pause is left in line.
        mutating func goOnIfNothingWaits() {
            guard endWaits, let stopped, playing == nil, !presses.contains(.pause) else { return }
            (playing, shown) = (stopped, stopped)
            stayQuiet()
        }

        /// The first press in line takes effect.
        mutating func deliver(at time: Date) {
            guard let press = presses.removeFirst() else { return }
            if !gesture.recordEvent(press == .play ? .play : .pause, at: time) {
                if press == .pause {
                    shown = playing ?? shown
                    playing = nil
                    stayQuiet()
                } else if !isKept {
                    playing = shown
                    stayQuiet()
                }
            }
            goOnIfNothingWaits()
        }
    }

    /// Calls, Pause and Play, the timer's gesture, two books, and an editor in
    /// random orders, each press delivered at once or after other things have
    /// happened: what plays is always what a listener expects.
    func testCallsAndPressesInAnyOrder() {
        var random = SeededGenerator(state: 489)
        let time = Date(timeIntervalSinceReferenceDate: 100)
        for round in 0..<600 {
            let call = Call()
            call.activates = true
            call.open(call.second)
            call.media.focus(ownerID: call.first)
            var expected = Expected(playing: call.first, shown: call.first)
            // No gesture, the one that ends with a Play, and two that end with a Pause.
            let pattern = ["", "pause,play,pause,play", "pause", "play,pause"][Int.random(in: 0..<4, using: &random)]
            call.media.updateGestureSettings(enabled: true, pattern: pattern, window: 2)
            expected.gesture.isEnabled = true
            expected.gesture.pattern = MediaGestureDetector.patternFromString(pattern)
            /// What has happened in this round, for a failure's words.
            var story: [String] = []
            for step in 0..<24 {
                // The last steps deliver what is still in line.
                switch step < 18 ? Int.random(in: 0..<9, using: &random) : 8 {
                case 0:
                    call.keepsAudio = Bool.random(using: &random)
                    story.append(call.keepsAudio ? "a phone call begins" : "a prompt begins")
                    call.send(.interruptionBegan(becauseRouteDisconnected: false))
                    expected.callBegins(keepingAudio: call.keepsAudio)
                case 1 where call.policy.isInterrupted:
                    let playsOn = Int.random(in: 0..<5, using: &random) > 0
                    story.append(playsOn ? "it ends" : "it ends for good")
                    call.send(.interruptionEnded(shouldResume: playsOn))
                    expected.callEnds(playingOn: playsOn)
                case 2, 3:
                    let press = Bool.random(using: &random) ? RemoteMediaCommandRequest.pause : .play
                    story.append("\(press.rawValue) pressed")
                    XCTAssertEqual(call.media.acceptRemoteCommand(press), .success)
                    expected.presses.append(press)
                case 4:
                    let isFirst = Bool.random(using: &random)
                    story.append(isFirst ? "the first book opens" : "the second book opens")
                    call.media.focus(ownerID: isFirst ? call.first : call.second)
                    expected.open(isFirst ? call.first : call.second)
                case 5:
                    story.append("an editor opens")
                    call.media.cancelInterruptionResume()
                    if let playing = call.playing {
                        call.playing = nil
                        call.media.updateNowPlayingInfo(ownerID: playing, title: "Book", author: "", isPlaying: false)
                    }
                    expected.openEditor()
                case 6...8 where !call.commands.isEmpty:
                    story.append("a press arrives")
                    call.commands.removeFirst()()
                    expected.deliver(at: time)
                default:
                    continue
                }
                guard call.playing == expected.playing else {
                    /// The name of the book `id`.
                    func name(_ id: UUID?) -> String { id.map { $0 == call.first ? "the first book" : "the second book" } ?? "nothing" }
                    return XCTFail("round \(round): \(story.joined(separator: ", ")): "
                        + "\(name(call.playing)) plays, not \(name(expected.playing))")
                }
            }
        }
    }

    /// The app's main queue delivers each command after the one before it.
    /// A scheduler that delivers one inside another must still not let the
    /// first reader's Pause, which ends last, pass for the second reader's,
    /// which is yet to come and keeps that book quiet after the call (Q106).
    func testADeliveryInsideAnotherSettlesNoPauseOfTheNextReader() {
        let call = Call()
        XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
        XCTAssertEqual(call.media.acceptRemoteCommand(.skipForward), .success)
        call.insideNextPause = {
            call.commands[1]()
            call.open(call.second)
            XCTAssertEqual(call.media.dispatchNow(.play, isSuppressed: false), .success)
            call.send(.interruptionBegan(becauseRouteDisconnected: false))
            XCTAssertEqual(call.media.acceptRemoteCommand(.pause), .success)
            call.send(.interruptionEnded(shouldResume: true))
        }
        call.commands[0]()
        XCTAssertEqual(call.commands.count, 3)
        XCTAssertEqual(call.plays, [call.second], "the first reader's Pause let the end of the call play")
        call.commands[2]()
        XCTAssertEqual(call.plays, [call.second])
        XCTAssertNil(call.playing)
    }

    // MARK: - The Audio Editor (FU18)

    /// While the audio editor is open the commands are its ten seconds, over a
    /// paused book and with none open. A book that plays behind it has its own,
    /// as it takes the presses then, and so has every book once it has closed.
    func testTheOpenEditorsSkipsAreOfferedUnlessABookPlays() {
        let coordinator = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        coordinator.commandsBeforeReaders = { [unowned self] in editorIsOpen ? .audioEditor : nil }
        XCTAssertEqual(coordinator.phoneRemoteCommands, .noBook)
        editorIsOpen = true
        XCTAssertEqual(coordinator.phoneRemoteCommands, .audioEditor, "with no book open")
        editorIsOpen = false

        let book = UUID()
        let unit = PhoneRemoteCommandPolicy(unit: .seconds30)
        coordinator.setup(
            ownerID: book, onPlay: {}, onPause: {}, onAudioRouteInvalidated: {}, onAudioRouteChangePause: {},
            onTogglePlayPause: {}, onSkipForward: {}, onSkipBackward: {}, isCurrentlyPlaying: { false }, bluetoothMonitoring: false
        )
        coordinator.installPhoneHandlers(
            .init(onInterruptionPause: {}, nowPlayingDetails: { .none }, remoteCommandPolicy: { unit }, prepareForDeactivation: {}),
            ownerID: book
        )
        coordinator.focus(ownerID: book)
        XCTAssertEqual(coordinator.phoneRemoteCommands, unit)

        editorIsOpen = true
        XCTAssertEqual(coordinator.phoneRemoteCommands, .audioEditor)
        coordinator.updateNowPlayingInfo(ownerID: book, title: "Notices", author: "", isPlaying: true)
        XCTAssertEqual(coordinator.phoneRemoteCommands, unit, "the book that plays")
        coordinator.updateNowPlayingInfo(ownerID: book, title: "Notices", author: "", isPlaying: false)
        XCTAssertEqual(coordinator.phoneRemoteCommands, .audioEditor)
        editorIsOpen = false
        XCTAssertEqual(coordinator.phoneRemoteCommands, unit, "the editor has closed")
    }

    // MARK: - Actions in Shortcuts (FR128)

    /// The actions of a test that may end.
    private var mayEnd: Set<Int> = []

    /// Two actions that wait at once, as for their books to load, each hear why no book could play, in whichever order
    /// they end. VoiceOver says it only once neither waits.
    func testEveryActionThatWaitsHearsWhyNoBookCouldPlay() async throws {
        let audio = PhoneAudioSession.shared
        // No book plays into a recording. The hold itself records nothing.
        audio.beginRecordingHold()
        defer { audio.endRecordingHold() }
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = schedule }
        let words = PhoneAudioWording.cannotPlayNow
        let start = VoiceOverAnnouncer.recordedAnnouncements.count
        let said = { VoiceOverAnnouncer.recordedAnnouncements.dropFirst(start).map(\.message).filter { $0 == words } }
        let actions = [0, 1].map { action in
            Task {
                try await audio.collectingRefusals {
                    while !self.mayEnd.contains(action) { try await Task.sleep(for: .milliseconds(10)) }
                }
            }
        }
        await waitForMainQueueTurnAsync()

        for (action, task) in actions.enumerated() {
            XCTAssertFalse(audio.audioMayStart())
            mayEnd.insert(action)
            let heard = try await task.value
            XCTAssertEqual(heard, Array(repeating: words, count: action + 1))
        }
        XCTAssertEqual(said(), [], "VoiceOver said it too")
        XCTAssertFalse(audio.audioMayStart())
        XCTAssertEqual(said(), [words])
    }

    // MARK: - Book Actions (Q91)

    /// A rename keeps the chosen book. An identically named replacement
    /// cannot take its place, even if it is now the only book in the list.
    func testMenuUsesTheChosenRowOrNamesTheMissingBook() throws {
        let book = Book(title: "Arrival board", format: .txt, filePath: "/Users/reader/one.txt", md5Hash: "one")
        let other = Book(title: book.title, format: .txt, filePath: "/Users/reader/two.txt", md5Hash: "two")
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book, other])
        let menu = PhoneBookMenu(book: book, library: library)
        var said: [String] = []
        var rename = book
        rename.title = "Sunday departures"
        library.library = Library(books: [other, rename])
        let row = try XCTUnwrap(menu.resolve { said.append($0) })
        XCTAssertEqual(row.id, book.id)
        XCTAssertEqual(row.title, rename.title)
        XCTAssertTrue(said.isEmpty)

        // The panel takes the updated row, with the original action.
        let request = try XCTUnwrap(menu.passwordRequest(for: row, changing: false))
        XCTAssertEqual(request.id, book.id)
        XCTAssertEqual(request.book.title, rename.title)
        XCTAssertNil(menu.passwordRequest(for: other, changing: false))
        XCTAssertNil(menu.passwordRequest(for: row, changing: true))

        library.library = Library(books: [other])
        XCTAssertNil(menu.resolve { said.append($0) })
        XCTAssertEqual(said, ["Arrival board is no longer in the library."])
    }

    // MARK: - Keys in the Reader

    /// Route keys to a silent, in-memory reader. To hold the load open,
    /// remove the fixture's content before the session takes its snapshot.
    private func session(loading: Bool) throws -> PhoneSession {
        let preferences = makeSandboxedPreferences("release-media-controls")
        let config = makeConfigService(fileURL: try makeSandboxDirectory("Release").appendingPathComponent("config.json"))
        let reader = makeLongBookReader(parts: 1)
        if loading {
            reader.isLoading = true
            reader.content = nil
            reader.errorMessage = nil
        }
        let session = PhoneSession(
            library: reader.libraryViewModel, settings: reader.settingsViewModel,
            soundEffects: SoundEffectService(preferences: preferences, player: SilentSoundEffectPlayer()),
            notificationCenter: NotificationCenter(), preferences: preferences,
            config: config, makeReader: { _ in reader }
        )
        let opened = session.open(reader.book)
        if opened == nil { reader.close() }
        XCTAssertNotNil(opened)
        return session
    }

    /// Headphones that leave take back a press that waits for its book to
    /// load (B508). The next press waits again.
    func testHeadphonesThatLeaveTakeBackAPressThatWaitsForTheLoad() throws {
        let session = try session(loading: true)
        defer { session.closeReader() }
        let reader = try XCTUnwrap(session.reader)
        session.togglePlayPause()
        XCTAssertTrue(session.playWhenLoaded)
        reader.withdrawPlaysForLostOutput()
        XCTAssertFalse(session.playWhenLoaded, "The book would begin on the speaker as its load ends")
        session.togglePlayPause()
        XCTAssertTrue(session.playWhenLoaded)
    }

    /// A book paused for a voice's preview goes on after it, unless the
    /// headphones left meanwhile (B508).
    func testABookPausedForAPreviewStaysPausedOnceTheHeadphonesLeave() throws {
        let session = try session(loading: false)
        defer { session.closeReader() }
        let reader = try XCTUnwrap(session.reader)
        reader.silenceSpeechForTesting()
        reader.phoneHooks.audioMayStart = { true }
        for leave in [false, true] {
            reader.playOrResume()
            // The reader hears from its speech on the next turn of the main queue,
            // of a start as of a pause. A preview never ends within that turn.
            XCTAssertTrue(eventually { reader.isPlaybackActivelyAdvancing })
            let goOn = try XCTUnwrap(session.pauseBookForPreview())
            XCTAssertFalse(reader.isPlaybackUnderWay)
            XCTAssertTrue(eventually { !reader.isPlaybackActivelyAdvancing })
            if leave { reader.withdrawPlaysForLostOutput() }
            goOn()
            XCTAssertEqual(reader.isPlaybackUnderWay, !leave)
        }
    }

    /// While a local book loads, K queues and cancels exactly like the Play
    /// button. A covered screen or a text field still keeps the key.
    func testPlayAndAppCommandsReachALoadingReader() throws {
        let session = try session(loading: true)
        let reader = try XCTUnwrap(session.reader)
        defer { reader.close() }
        guard reader.isLoading, reader.content == nil else { return XCTFail("The test needs a book still loading") }
        let view = PhoneReaderView(session: session)
        var available = true
        let screen = PhoneShortcuts(kind: .reader, actions: PhoneShortcuts.reader, available: { available }, handler: view.readerHandler)
        let entries = screen.entries(bindings: ShortcutAction.defaultBindings)
        let dispatcher = ShortcutPressDispatcher(
            bindings: Dictionary(grouping: entries, by: \.0).mapValues { $0.map(\.1) },
            doublePressTime: { 0.5 }, perform: { screen.run($0, for: .screen) }
        )
        /// A synthetic key press through the real single and double press dispatcher.
        func pressK(at time: Double, typing: Bool = false) {
            dispatcher.handle(.init(stroke: KeyBinding(key: "k"), time: time, window: nil, kind: .reader,
                                    textInputIsFocused: typing, isRepeat: false))
        }
        pressK(at: 1)
        XCTAssertTrue(session.playWhenLoaded)
        available = false
        pressK(at: 2)
        XCTAssertTrue(session.playWhenLoaded)
        available = true
        pressK(at: 3, typing: true)
        XCTAssertTrue(session.playWhenLoaded)
        pressK(at: 4)
        XCTAssertFalse(session.playWhenLoaded)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertNil(view.readerHandler(.skipForward))
        XCTAssertNil(view.readerHandler(.showHeadingList))
        XCTAssertNotNil(view.readerHandler(.goToLibrary))
        XCTAssertNotNil(view.readerHandler(.goToPage), "Go To can wait for the book as its button does")

        // Make Sync Now answer locally and collect the three commands'
        // words without speaking or touching a sync folder.
        guard !SyncCenter.shared.status.isOn else { return XCTFail("Test sync must be off") }
        let schedule = PhoneAnnouncer.schedule
        defer { PhoneAnnouncer.schedule = schedule }
        PhoneAnnouncer.schedule = { _, work in work() }
        for action in [ShortcutAction.speakImportProgress, .speakDownloadProgress, .syncNow] {
            let run = try XCTUnwrap(view.readerHandler(action), action.rawValue)
            let expected = try XCTUnwrap(PhoneShortcuts.commonHandler(action, library: session.library))
            let words = VoiceOverAnnouncer.collectingAnnouncements { run() }.map(\.message)
            XCTAssertFalse(words.isEmpty, action.rawValue)
            XCTAssertEqual(words, VoiceOverAnnouncer.collectingAnnouncements { expected() }.map(\.message), action.rawValue)
        }
    }

    /// A key given to a command that can do nothing for the book in front says why, as on the Mac: Release Media Controls where the
    /// book holds none, and those for a book of the reading list, of a feed or of the web. Each press ended in silence.
    func testTheKeysOfCommandsThatDoNothingForTheBookSayWhy() throws {
        let session = try session(loading: false)
        let reader = try XCTUnwrap(session.reader)
        defer { reader.close() }
        XCTAssertFalse(reader.canReleaseMediaControls, "The book has never played")

        let poster = VoiceOverAnnouncer.poster, schedule = PhoneAnnouncer.schedule
        defer { (VoiceOverAnnouncer.poster, PhoneAnnouncer.schedule) = (poster, schedule) }
        var said: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in said.append(announcement.message) }
        PhoneAnnouncer.schedule = { _, work in work() }
        let reasons: [(ShortcutAction, String)] = [
            (.releaseMediaControls, MediaControlsWording.notHeld),
            (.nextInReadingList, ReadingListReaderWording.notReadFromReadingList),
            (.previousInReadingList, ReadingListReaderWording.notReadFromReadingList),
            (.moveToLibrary, FeedWording.nothingToMoveToLibrary),
            (.reloadFromWeb, WebSourceWording.notFromWeb)
        ]
        for (command, reason) in reasons {
            said = []
            let press = try XCTUnwrap(PhoneReaderView(session: session).readerHandler(command), "\(command.rawValue) does nothing")
            press()
            _ = eventually { !said.isEmpty }
            XCTAssertEqual(said, [reason], command.rawValue)
        }
    }
}
