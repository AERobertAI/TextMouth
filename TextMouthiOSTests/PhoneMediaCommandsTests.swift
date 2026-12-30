import XCTest
@testable import TextMouth

/// What the iPhone's lock screen, headphones, and AirPods are offered, as the
/// Now Playing coordinator decides it with the readers it has. The coordinator
/// is the test's own and touches no command of the system's.
@MainActor
final class PhoneMediaCommandsTests: XCTestCase {
    /// Whether the test's audio editor is open.
    private var editorIsOpen = false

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

    // MARK: - Release Media Controls

    /// A key given to Release Media Controls says so where the book holds none, as the Mac does and the guide tells. The reader's
    /// screen took the command only while there was something to release, so the press ended in silence.
    func testTheKeyForReleaseMediaControlsAnswersWhereTheBookHoldsNone() throws {
        let reader = makeLongBookReader(parts: 1)
        defer { reader.close() }
        let preferences = makeSandboxedPreferences("release-media-controls")
        let session = PhoneSession(
            library: reader.libraryViewModel, settings: reader.settingsViewModel,
            soundEffects: SoundEffectService(preferences: preferences, player: SilentSoundEffectPlayer()),
            notificationCenter: NotificationCenter(), preferences: preferences,
            config: makeConfigService(fileURL: try makeSandboxDirectory("Release").appendingPathComponent("config.json")),
            makeReader: { _ in reader }
        )
        XCTAssertNotNil(session.open(reader.book))
        XCTAssertFalse(reader.canReleaseMediaControls, "The book has never played")

        let press = try XCTUnwrap(PhoneReaderView(session: session).readerHandler(.releaseMediaControls), "The key does nothing")
        let said = VoiceOverAnnouncer.collectingAnnouncements { press() }
        XCTAssertEqual(said.map(\.message), [MediaControlsWording.notHeld])
    }
}
