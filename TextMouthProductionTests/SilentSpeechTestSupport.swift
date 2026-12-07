import XCTest
@testable import TextMouth

/// Speech in a hosted test that no stop is trusted to keep silent (B53).
///
/// Many hosted tests start a real speech service speaking, check what speech or its reader did, and stop it before
/// the main run loop turns. That was to keep them silent: the synthesizer had not started the utterance yet. But on
/// December 7, 2026 one such test read its text aloud through the user's speakers until its test host was ended: the
/// stop did not keep the synthesizer from speaking. A test must be silent even should a stop fail, so these tests
/// hand their utterances to nothing.
///
/// Real speech is measured only on GitHub's runners (`SpeechStopSameTurnProbeTests`).
extension SpeechService {
    /// Hand every utterance of direct speech to nothing, in the synthesizer's place, so that nothing a test starts
    /// is heard. Nothing starts, so no callback comes and no watchdog ticks, as for any test's recorder
    /// (`_directUtteranceRecorderForTesting`); everything speech decides before it hands an utterance over is as in
    /// the app.
    func silenceDirectSpeechForTesting() {
        _directUtteranceRecorderForTesting = { _ in }
    }
}
