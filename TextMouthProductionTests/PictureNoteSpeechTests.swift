import AVFoundation
import XCTest
@testable import TextMouth

/// The sound before a picture's description against a real voice's first word
/// (FR64): what `PictureNoteTests` can't tell with voices that hand over
/// silence.
final class PictureNoteSpeechTests: XCTestCase {

    /// What the test made that a synthesizer may still call, kept until the
    /// test process ends, as `StoppableSynthesizerSpeechTests` keeps its own.
    @MainActor private static var keptForTheProcess: [AnyObject] = []

    /// Direct speech at its fastest begins a description's first word only
    /// once the sound has been heard: the word is reported that long after
    /// the sound was asked for, or later. Without the wait both begin
    /// together, and at 650 words a minute the sound covers more than one word.
    ///
    /// The times are those of the request and of the report, not of what is
    /// heard: a synthesizer may report a word ahead of its sound, and the
    /// runner has no audio device. They hold because the voice gets the
    /// description only once that time is over (`PictureNoteTests`).
    @MainActor
    func testTheFirstWordComesAfterTheSoundInTheFastestDirectSpeech() throws {
        try TestMachine.skipUnlessGitHubRunner("This test speaks with a real voice")
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("picture-note-voice"))
        try warmedUp(speech.currentVoice, printingAs: "PICTURE NOTE")
        speech.wordsPerMinute = SettingsPolicy.wordsPerMinute.range.upperBound
        let sounds = TimedSoundEffects(preferences: makeSandboxedPreferences("picture-note-times"), player: SilentSoundEffectPlayer())
        speech.soundEffects = sounds
        Self.keptForTheProcess += [speech, sounds]
        let before = "Quillwort edges the salt flats beyond the ferry slip. "
        // Longer than a render may be, so that nothing but the direct voice speaks.
        let text = before + String(PictureNoteMark.character) + String(repeating: "Boats lie on the mud. ", count: 5_000)
        XCTAssertGreaterThan(text.utf16Length, SpeechRenderCoordinator.maximumTextLength)
        /// When the first word of the description was reported.
        var firstWord: TimeInterval?
        speech.onWordSpoken = { range, _ in
            guard range.location >= before.utf16Length, firstWord == nil else { return }
            firstWord = ProcessInfo.processInfo.systemUptime
        }

        speech.speak(text)
        let isReported = eventually(within: 30) { firstWord != nil }
        speech.stop()

        XCTAssertTrue(isReported, "no word of the description was reported within 30 seconds")
        XCTAssertEqual(sounds.times.count, 1)
        let wait = try XCTUnwrap(firstWord) - XCTUnwrap(sounds.times.first)
        print("PICTURE NOTE first word \(Int((wait * 1_000).rounded())) ms after its sound was asked for")
        XCTAssertGreaterThanOrEqual(wait, PictureNoteSound.longestLead)
    }
}

/// Sounds that only note when a picture's was asked for.
final class TimedSoundEffects: SoundEffectService {
    /// The system's uptime at each picture's sound.
    var times: [TimeInterval] = []

    override func play(for event: SoundEvent) {
        if event == .pictureDescription { times.append(ProcessInfo.processInfo.systemUptime) }
    }
}
