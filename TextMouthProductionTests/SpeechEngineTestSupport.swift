import XCTest
@testable import TextMouth

/// Waiting for the speech engine's queue, and rendered audio that plays
/// silence, for the hosted tests of speech and its engine (B48).
///
/// These helpers name the app's own types, so only the hosted bundle may
/// compile them: AudioTestFixtures.swift, where they began, is shared with
/// the host-free bundle, TextMouthModuleTests, which links nothing of the
/// app (project.yml).
extension XCTestCase {
    /// Waits until every call handed to `engine`'s queue has run, then for a
    /// turn of the main queue, where their results land: a play, a pause, a
    /// resume, or a stop handed over has settled when this returns (B48).
    /// Each wait has a limit.
    @MainActor
    func settle(_ engine: AudioEngineService, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(engine._waitForEngineQueueForTesting(), "the engine's queue did not empty", file: file, line: line)
        waitForMainQueueTurn()
    }

    /// Installs in `speech`'s engine, made now if speech has none, five
    /// seconds of silence as audio rendered from `text` in `speech`'s
    /// current voice, its frames spread evenly over the whole text, so that
    /// speech may switch to it. The engine plays at volume 0, and silence
    /// besides. Call it after `speak(_:)`, which lets go of earlier rendered
    /// audio.
    ///
    /// - Returns: The engine.
    @MainActor
    @discardableResult
    func installSilentRenderedAudio(of text: String, in speech: SpeechService) -> AudioEngineService {
        let engine = speech.audioEngine
        engine.setVolume(0)
        engine._installRenderedAudioForTesting(
            signature: SpeechRenderRequest(text: text, voice: speech.currentVoice).signature,
            lasting: 5
        )
        engine._configureFrameMapForTesting([(0, 0), (text.utf16.count, 110_250)], totalFrames: 110_250)
        return engine
    }
}
