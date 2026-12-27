import XCTest
@testable import TextMouth

/// Capture announcements across a wait in either hosted suite. Nothing
/// reaches VoiceOver, even when the test follows a sheet's dismissal.
@MainActor
final class AnnouncementCapture {
    /// The words announced, oldest first.
    private(set) var messages: [String] = []
    private let previous: VoiceOverAnnouncer.Poster
    private let previousResults: AnnouncementResults?

    /// For delayed results, use an idle queue that needs no system report.
    /// Other tests keep the queue they set up.
    init(includingResults: Bool = false) {
        previous = VoiceOverAnnouncer.poster
        previousResults = includingResults ? VoiceOverAnnouncer.results : nil
        if includingResults {
            VoiceOverAnnouncer.results = AnnouncementResults(reports: { false }, playing: { false })
        }
        VoiceOverAnnouncer.poster = { [weak self] announcement, _ in
            self?.messages.append(announcement.message)
        }
    }

    /// Restore both hooks, even when the test throws.
    func stop() {
        VoiceOverAnnouncer.poster = previous
        if let previousResults { VoiceOverAnnouncer.results = previousResults }
    }
}

/// Speech in a hosted test that no stop is trusted to keep silent (B53).
///
/// Many hosted tests start a real speech service speaking, check what speech or its reader did, and stop it before
/// the main run loop turns. That was to keep them silent: the synthesizer had not started the utterance yet. But on
/// December 7, 2026 one such test read its text aloud through the user's speakers until its test host was ended: a
/// stop sent before the synthesizer starts what it was handed is lost, and the synthesizer speaks it all the same. A
/// test must be silent even should a stop fail, so these tests hand their utterances to nothing.
///
/// Every speech service a hosted test makes, itself or through a reader, is silenced in the function that makes it,
/// or the test runs on GitHub's runners only (`TestMachine.skipUnlessGitHubRunner`); `trap-lint.py`'s `real-speech`
/// rule checks it. Real speech is measured only on GitHub's runners (`SpeechStopSameTurnProbeTests`).
extension SpeechService {
    /// Hand every utterance of direct speech to nothing, in the synthesizer's place, so that nothing a test starts
    /// is heard. Nothing starts, so no callback comes and no watchdog ticks, as for any test's recorder
    /// (`_directUtteranceRecorderForTesting`); everything speech decides before it hands an utterance over is as in
    /// the app. A recorder the test set already is kept: it silences speech too.
    func silenceDirectSpeechForTesting() {
        guard _directUtteranceRecorderForTesting == nil else { return }
        _directUtteranceRecorderForTesting = { _ in }
    }
}

extension XCTestCase {
    /// Let both test hosts follow the voice chosen as a reader opens,
    /// with every utterance going to the silent recorder.
    @MainActor
    func makeSilentSpeech(defaults: UserDefaults, lookup: VoiceLookup) -> SpeechService {
        let speech = SpeechService(userDefaults: defaults, voiceLookup: lookup)
        speech.silenceDirectSpeechForTesting()
        return speech
    }
}

extension ReaderViewModel {
    /// Silence everything this reader would speak with the system synthesizer: its book's direct speech
    /// (`SpeechService.silenceDirectSpeechForTesting()`) and its Where Am I? announcements, which have a synthesizer
    /// of their own (`_whereAmIUtteranceRecorderForTesting`). Audio the reader plays from an audiobook's files is
    /// not touched. A recorder the test set already is kept.
    func silenceSpeechForTesting() {
        speechService.silenceDirectSpeechForTesting()
        if _whereAmIUtteranceRecorderForTesting == nil {
            _whereAmIUtteranceRecorderForTesting = { _ in }
        }
    }
}

extension XCTestCase {
    /// Open a recording to check how the reader keeps a place. The caller
    /// moves the cursor by hand and closes the reader without playing.
    @MainActor
    func stoppedAudioReader(for book: Book, in library: LibraryViewModel) -> ReaderViewModel {
        let settings = SettingsViewModel(initializeServices: false, userDefaults: makeSandboxedPreferences("audio-place"))
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: settings, autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: NotificationCenter(), nowPlaying: NowPlayingService(installsSystemIntegrations: false)
        )
        reader.silenceSpeechForTesting()
        return reader
    }
}
