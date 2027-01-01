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
                    self?.plays.append(id)
                    self?.playing = id
                },
                onPause: { [weak self] in
                    self?.pauses.append(id)
                    self?.playing = nil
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
