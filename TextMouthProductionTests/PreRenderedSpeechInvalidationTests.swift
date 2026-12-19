import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Rendered speech carries a signature of everything its audio depends on:
/// the exact spoken text and the voice. Pre-rendered audio is played only for
/// speech with the same signature, so a change to the voice, a substitution
/// rule, the punctuation pauses, or the skipped sections after a chapter was
/// rendered ahead can never make it play audio that disagrees with the text,
/// offsets, and settings in effect.
///
/// Look-ahead renders go through a stand-in, never the system synthesizer.
/// Speech that a test starts is stopped before the main run loop turns, and
/// the speech service's own background renders are then refused before they
/// begin, so nothing is heard.
@MainActor
final class PreRenderedSpeechInvalidationTests: XCTestCase {

    // MARK: - Signature equality and hashing

    /// The same text rendered with the same voice has one signature, which
    /// hashes alike, so it works as a set member and dictionary key.
    func testSameTextAndVoiceShareOneSignature() {
        let first = SpeechRenderSignature(text: "The ferry left at noon.", voiceIdentifier: "voice.a")
        let second = SpeechRenderSignature(text: "The ferry left at noon.", voiceIdentifier: "voice.a")

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertEqual(Set([first, second]).count, 1)
    }

    /// Any change to the text changes the signature: a different character
    /// at the same length, and a different length.
    func testAnyChangeToTheTextChangesTheSignature() {
        let original = SpeechRenderSignature(text: "The ferry left at noon.", voiceIdentifier: "voice.a")
        let sameLength = SpeechRenderSignature(text: "The ferry left at nine.", voiceIdentifier: "voice.a")
        let longer = SpeechRenderSignature(text: "The ferry left at noon..", voiceIdentifier: "voice.a")

        XCTAssertNotEqual(original, sameLength)
        XCTAssertEqual(original.textUTF16Length, sameLength.textUTF16Length)
        XCTAssertNotEqual(original, longer)
        XCTAssertEqual(Set([original, sameLength, longer]).count, 3)
    }

    /// The text's length is counted in UTF-16 code units, the units of every
    /// offset into spoken text, so emoji and accents count as speech does.
    func testTextLengthIsCountedInUTF16CodeUnits() {
        let signature = SpeechRenderSignature(text: "Café 🎙️", voiceIdentifier: nil)

        XCTAssertEqual(signature.textUTF16Length, "Café 🎙️".utf16.count)
    }

    /// Two encodings of the same accented letters are equal Swift strings,
    /// yet the synthesizer receives different characters, so they sign
    /// differently, even when their UTF-16 lengths agree.
    func testCanonicallyEquivalentSpellingsSignDifferently() {
        // An "a" with two combining marks, in either order: Swift treats the
        // strings as equal, but their characters differ.
        let marksInOneOrder = "a\u{0301}\u{0316}"
        let marksInTheOtherOrder = "a\u{0316}\u{0301}"
        XCTAssertEqual(marksInOneOrder, marksInTheOtherOrder)

        let first = SpeechRenderSignature(text: marksInOneOrder, voiceIdentifier: "voice.a")
        let second = SpeechRenderSignature(text: marksInTheOtherOrder, voiceIdentifier: "voice.a")

        XCTAssertEqual(first.textUTF16Length, second.textUTF16Length)
        XCTAssertNotEqual(first, second)
        // A precomposed letter and its decomposed spelling differ too.
        XCTAssertNotEqual(
            SpeechRenderSignature(text: "\u{00E9}", voiceIdentifier: nil),
            SpeechRenderSignature(text: "e\u{0301}", voiceIdentifier: nil)
        )
    }

    /// The same text in another voice is other audio, and the system's
    /// default voice is a voice of its own.
    func testAnotherVoiceChangesTheSignature() {
        let text = "The ferry left at noon."
        let first = SpeechRenderSignature(text: text, voiceIdentifier: "voice.a")

        XCTAssertNotEqual(first, SpeechRenderSignature(text: text, voiceIdentifier: "voice.b"))
        XCTAssertNotEqual(first, SpeechRenderSignature(text: text, voiceIdentifier: nil))
        XCTAssertEqual(
            SpeechRenderSignature(text: text, voiceIdentifier: nil),
            SpeechRenderSignature(text: text, voiceIdentifier: nil)
        )
    }

    /// Turning substitutions off as a whole changes the spoken text, and so
    /// the signature, as switching off each rule does. The switch is saved in
    /// the user's preferences when flipped, so two services are compared here
    /// instead.
    func testTurningSubstitutionsOffChangesTheSignature() {
        let text = "Gulls circled the harbour wall."
        let substituting = TextSubstitutionService(rules: [Self.harbourSpelling], isEnabled: true)
        let notSubstituting = TextSubstitutionService(rules: [Self.harbourSpelling], isEnabled: false)

        XCTAssertNotEqual(
            SpeechRenderSignature(text: substituting.transform(text).modifiedText, voiceIdentifier: nil),
            SpeechRenderSignature(text: notSubstituting.transform(text).modifiedText, voiceIdentifier: nil)
        )
    }

    /// Every repeated-symbol setting shapes the spoken text, and so the
    /// signature: another style, Never collapse, or a set without the
    /// separator's symbol each sign a chapter with a separator differently.
    func testRepeatedSymbolSettingsChangeTheSignature() {
        let text = "Gulls circled the harbour wall.\n\n* * * * * * *"
        let symbols = SettingsPolicy.repeatedSymbolSet.defaultValue
        let signature = { (rule: RepeatedSymbolRule) in
            SpeechRenderSignature(text: rule.apply(to: text).text, voiceIdentifier: "voice.a")
        }
        let changed = [
            RepeatedSymbolRule(style: .leaveOut, threshold: 4, symbols: symbols),
            RepeatedSymbolRule(style: .repeatEach, threshold: 4, symbols: symbols),
            RepeatedSymbolRule(style: .sayCount, threshold: -1, symbols: symbols),
            RepeatedSymbolRule(style: .sayCount, threshold: 8, symbols: symbols),
            RepeatedSymbolRule(style: .sayCount, threshold: 4, symbols: "-="),
        ]
        for rule in changed {
            XCTAssertNotEqual(signature(rule), signature(.standard), "\(rule)")
        }
    }

    /// A render request signs exactly the text and voice it hands the
    /// synthesizer.
    func testRenderRequestSignsItsTextAndVoice() {
        let voice = AVSpeechSynthesisVoice.speechVoices().first
        let request = SpeechRenderRequest(text: "Harbour lights.", voice: voice)

        XCTAssertEqual(
            request.signature,
            SpeechRenderSignature(text: "Harbour lights.", voiceIdentifier: voice?.identifier)
        )
        XCTAssertEqual(
            SpeechRenderRequest(text: "Harbour lights.", voice: nil).signature,
            SpeechRenderSignature(text: "Harbour lights.", voiceIdentifier: nil)
        )
    }

    // MARK: - Look-ahead renders

    /// The look-ahead renders the next chapter's prepared speech, exactly as
    /// playback would speak it, in the voice chosen now.
    func testLookAheadRendersTheNextChaptersPreparedSpeech() throws {
        try withReader(punctuationPauseLevel: 2) { reader, renders in
            startSpeakingSilently(reader)

            let request = try XCTUnwrap(renders.requested.first?.request)
            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1)
            XCTAssertEqual(request.text, reader.preparedSpeech(forChapterAt: 1)?.text)
            XCTAssertEqual(request.voice?.identifier, reader.speechService.currentVoice?.identifier)
        }
    }

    /// Discarding the look-ahead abandons a render still running: the render
    /// installs no audio, and nothing is looked ahead to.
    func testDiscardingTheLookAheadAbandonsARenderStillRunning() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let running = try XCTUnwrap(renders.startNext())

            reader.discardLookAhead()
            renders.finishRunning()

            XCTAssertNil(reader.lookAhead)
            XCTAssertFalse(running.engine.hasRenderedAudio)
        }
    }

    /// Moving to another chapter discards the look-ahead the same way, even
    /// while its render is still running.
    func testNavigatingToAnotherChapterAbandonsTheLookAhead() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let running = try XCTUnwrap(renders.startNext())
            // Stopped, so moving to another chapter starts no speech.
            reader.speechService.isSpeaking = false

            reader.navigateTo(chapterIndex: 2, characterOffset: 0)
            renders.finishRunning()

            XCTAssertNil(reader.lookAhead)
            XCTAssertFalse(running.engine.hasRenderedAudio)
        }
    }

    /// Stopping speech abandons the look-ahead too, even while its render
    /// runs, so a stopped reader holds no rendered audio; the next Play
    /// chooses the next chapter afresh.
    func testStoppingAbandonsTheLookAhead() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let running = try XCTUnwrap(renders.startNext())

            reader.stop()
            renders.finishRunning()

            XCTAssertNil(reader.lookAhead)
            XCTAssertFalse(running.engine.hasRenderedAudio)
        }
    }

    /// A look-ahead chosen again is a new render even for the same chapter:
    /// the render it replaced never starts.
    func testAReplacedLookAheadNeverStartsEvenForTheSameChapter() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            reader.preRenderNextChapter()

            let started = renders.startNext()

            XCTAssertEqual(renders.requested.count, 2)
            // A count assertion does not stop the test, so read the second
            // render through the safe subscript.
            let replacement = try XCTUnwrap(renders.requested[safe: 1], "the reader queued no second render")
            XCTAssertTrue(started?.engine === replacement.engine)
            XCTAssertTrue(reader.lookAhead?.engine === replacement.engine)
        }
    }

    /// With nothing changed, the finished look-ahead is adopted the moment
    /// its chapter begins: its audio plays at once, the offsets are those of
    /// the chapter's prepared speech, and the chapter after it is looked
    /// ahead to next.
    func testAFinishedLookAheadIsAdoptedWhenItsChapterBegins() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.renderNext()
            let expected = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1))

            let start = finishChapter(reader)

            XCTAssertEqual(start.chapterIndex, 1)
            XCTAssertTrue(start.isSpeaking)
            let firstRender = try XCTUnwrap(renders.requested[safe: 0], "the reader queued no render")
            XCTAssertEqual(start.adoptedSignature, firstRender.request.signature)
            XCTAssertEqual(start.spokenText, expected.text)
            XCTAssertEqual(start.offsetMap, expected.offsetMap)
            XCTAssertEqual(renders.requested.count, 2)
            XCTAssertEqual(renders.requested.last?.request.text, reader.preparedSpeech(forChapterAt: 2)?.text)
        }
    }

    // MARK: - Inputs changed after the next chapter was queued

    // Each test holds the look-ahead render, changes one setting that shapes
    // the next chapter's audio while the render runs or after it finished,
    // and then ends the chapter. Audio rendered before the change must never
    // play: the next chapter starts from its current text, with the offsets
    // of its prepared speech.

    /// A voice chosen for the book never plays the chapter in the old voice.
    func testChoosingAnotherVoiceNeverPlaysAudioInTheOldVoice() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.setLocalVoice(try self.anotherVoice(than: reader.speechService.currentVoice))
            }
        }
    }

    /// A substitution rule added in Settings applies to the next chapter.
    func testAddingASubstitutionRuleNeverPlaysTheUnsubstitutedAudio() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.substitutionService.rules.append(Self.seabirdsForGulls)
            }
        }
    }

    /// An edited replacement applies to the next chapter.
    func testEditingASubstitutionRuleNeverPlaysTheOldReplacement() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.substitutionService.rules[0].replacement = "port"
            }
        }
    }

    /// A rule switched off no longer applies to the next chapter.
    func testDisablingASubstitutionRuleNeverPlaysTheSubstitutedAudio() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.substitutionService.rules[0].isEnabled = false
            }
        }
    }

    /// A new punctuation pause level applies to the next chapter.
    func testChangingThePunctuationPausesNeverPlaysTheOldPauses() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.settingsViewModel.punctuationPauseLevel = 2
            }
        }
    }

    /// A section skipped in the next chapter is not heard.
    func testSkippingASectionNeverPlaysTheSkippedSection() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing) { reader in
                reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
            }
        }
    }

    /// A section included again in the next chapter is heard.
    func testIncludingASectionAgainNeverPlaysTheChapterWithoutIt() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing, skipping: ["Market"]) { reader in
                reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
            }
        }
    }

    /// A repeated-symbol style chosen in Settings applies to the next
    /// chapter: its separator, rendered as a count, is never played.
    func testChangingTheRepeatedSymbolStyleNeverPlaysTheOldAudio() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing, chapters: Self.separatorChapters) { reader in
                reader.substitutionService.repeatedSymbolStyle = .leaveOut
            }
        }
    }

    /// Checking Never collapse applies to the next chapter: its separator is
    /// read symbol by symbol, not from the count rendered before.
    func testChangingTheRepeatedSymbolThresholdNeverPlaysTheOldAudio() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing, chapters: Self.separatorChapters) { reader in
                reader.substitutionService.repeatedSymbolThreshold = -1
            }
        }
    }

    /// A symbol taken out of the set applies to the next chapter.
    func testChangingTheRepeatedSymbolSetNeverPlaysTheOldAudio() throws {
        for timing in ChangeTiming.allCases {
            try assertStaleLookAheadIsNotPlayed(when: timing, chapters: Self.separatorChapters) { reader in
                reader.substitutionService.repeatedSymbolSet = "-="
            }
        }
    }

    /// Speed is applied as the audio plays, not when it is rendered, so a
    /// speed chosen while the next chapter renders keeps its instant start,
    /// and the chapter plays at the new speed.
    func testChoosingASpeedWhileRenderingKeepsTheInstantStartAtTheNewSpeed() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let render = try XCTUnwrap(renders.startNext())
            let newSpeed: Double = reader.speechService.wordsPerMinute == 300 ? 400 : 300
            reader.adjustSpeed(delta: newSpeed - reader.speechService.wordsPerMinute)
            renders.finishRunning()

            let start = finishChapter(reader)

            XCTAssertEqual(reader.speechService.wordsPerMinute, newSpeed)
            XCTAssertEqual(start.adoptedSignature, render.request.signature)
            XCTAssertEqual(
                Double(start.playbackRate),
                AudioEngineService.speedMultiplier(
                    wpm: newSpeed,
                    renderWPM: reader.speechService.audioEngine.renderWPM
                ),
                accuracy: 0.0001
            )
        }
    }

    /// Pitch is applied as the audio plays as well, so a pitch chosen after
    /// the next chapter rendered keeps its instant start at the new pitch.
    func testChoosingAPitchAfterRenderingKeepsTheInstantStartAtTheNewPitch() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.renderNext()
            let newPitch = reader.speechService.pitchMultiplier < 1.5 ? 1.8 : 0.8
            reader.adjustPitch(to: newPitch)

            let start = finishChapter(reader)

            let firstRender = try XCTUnwrap(renders.requested[safe: 0], "the reader queued no render")
            XCTAssertEqual(start.adoptedSignature, firstRender.request.signature)
            XCTAssertEqual(
                Double(start.playbackPitchCents),
                AudioEngineService.pitchCents(for: newPitch),
                accuracy: 0.01
            )
        }
    }

    /// A render whose inputs changed while it ran is dropped as it finishes,
    /// although it produced audio, so it is never kept as the look-ahead.
    func testARenderWhoseInputsChangedWhileItRanIsDroppedWhenItFinishes() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let running = try XCTUnwrap(renders.startNext())
            reader.settingsViewModel.punctuationPauseLevel = 2

            renders.finishRunning()

            XCTAssertTrue(running.engine.hasRenderedAudio)
            XCTAssertNil(reader.lookAhead)
        }
    }

    /// A look-ahead render that fails leaves nothing to look ahead to, and
    /// its chapter starts from its text.
    func testAFailedRenderLeavesItsChapterToStartFromItsText() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.startNext()
            renders.finishRunning(succeeding: false)
            let current = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1))

            let start = finishChapter(reader)

            XCTAssertNil(start.adoptedSignature)
            XCTAssertEqual(start.chapterIndex, 1)
            XCTAssertEqual(start.spokenText, current.text)
            XCTAssertEqual(start.offsetMap, current.offsetMap)
        }
    }

    // MARK: - Re-arming the look-ahead

    // A change to a setting that shapes the next chapter's audio, made while
    // speech plays, abandons the look-ahead render at once and queues one
    // render of the chapter's current speech, so the next chapter keeps its
    // instant start.

    /// A voice chosen for this book.
    func testChoosingAVoiceForTheBookReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.setLocalVoice(try self.anotherVoice(than: reader.speechService.currentVoice))
        }
    }

    /// A voice chosen in Settings: the speech service adopts it, then the
    /// reader is told that speech settings changed.
    func testAVoiceChosenInSettingsReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.speechService.currentVoice = try self.anotherVoice(than: reader.speechService.currentVoice)
            reader.notificationCenter.post(name: .speechSettingsChanged, object: nil)
        }
    }

    /// A substitution rule added in Settings.
    func testAddingASubstitutionRuleReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.substitutionService.rules.append(Self.seabirdsForGulls)
        }
    }

    /// A substitution rule switched off in Settings.
    func testDisablingASubstitutionRuleReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.substitutionService.rules[0].isEnabled = false
        }
    }

    /// A new punctuation pause level. The settings model reports each change
    /// more than once, and the look-ahead is still re-armed only once.
    func testChangingThePunctuationPausesReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.settingsViewModel.punctuationPauseLevel = 3
        }
    }

    /// A section of the next chapter skipped.
    func testSkippingASectionOfTheNextChapterReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce { reader in
            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
        }
    }

    /// A skipped section of the next chapter included again.
    func testIncludingASectionAgainReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce(skipping: ["Market"]) { reader in
            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
        }
    }

    /// A repeated-symbol style chosen in Settings.
    func testChangingTheRepeatedSymbolStyleReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce(chapters: Self.separatorChapters) { reader in
            reader.substitutionService.repeatedSymbolStyle = .leaveOut
        }
    }

    /// A repeated-symbol threshold chosen in Settings.
    func testChangingTheRepeatedSymbolThresholdReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce(chapters: Self.separatorChapters) { reader in
            reader.substitutionService.repeatedSymbolThreshold = 9
        }
    }

    /// A repeated-symbol set edited in Settings.
    func testChangingTheRepeatedSymbolSetReArmsTheLookAheadOnce() throws {
        try assertChangeReArmsTheLookAheadOnce(chapters: Self.separatorChapters) { reader in
            reader.substitutionService.repeatedSymbolSet = "-="
        }
    }

    /// Skipping every section of the next chapter silences it, so the
    /// look-ahead moves on to the chapter after it.
    func testSilencingTheNextChapterReArmsForTheChapterAfterIt() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)

            for heading in ["Harbour", "Market"] {
                reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == heading }))
            }

            XCTAssertEqual(reader.lookAhead?.chapterIndex, 2)
            XCTAssertTrue(reader.lookAhead?.engine === renders.requested.last?.engine)
            XCTAssertEqual(renders.requested.last?.request.signature, reader.currentRenderSignature(forChapterAt: 2))
        }
    }

    /// Once the re-armed render finishes, the next chapter starts at once
    /// from audio of its current speech.
    func testAReArmedLookAheadStartsTheNextChapterAtOnceWithTheNewSettings() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.startNext()
            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
            // The abandoned render finishes first, then the re-armed one.
            renders.finishRunning()
            renders.renderNext()
            let current = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1))

            let start = finishChapter(reader)

            XCTAssertEqual(renders.requested.count, 3)
            let rearmedRender = try XCTUnwrap(renders.requested[safe: 1], "the reader queued no second render")
            XCTAssertEqual(start.adoptedSignature, rearmedRender.request.signature)
            XCTAssertEqual(start.spokenText, current.text)
            XCTAssertEqual(start.offsetMap, current.offsetMap)
        }
    }

    /// Changes that leave the next chapter's audio as it was keep its render
    /// running: a section skipped in the chapter being spoken, a substitution
    /// rule that matches only that chapter, and new speed and pitch, chosen
    /// for the book or in Settings.
    func testChangesThatLeaveTheNextChaptersAudioAloneKeepTheLookAhead() throws {
        try withReader(substitutions: [Self.harbourSpelling]) { reader, renders in
            startSpeakingSilently(reader)
            let render = try XCTUnwrap(renders.startNext())

            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Crossing" }))
            reader.substitutionService.rules.append(Self.pierForQuay)
            reader.adjustSpeed(delta: reader.speechService.wordsPerMinute < 600 ? 25 : -25)
            reader.adjustPitch(to: reader.speechService.pitchMultiplier < 1.5 ? 1.8 : 0.8)
            reader.settingsViewModel.wordsPerMinute = 250
            drainMainQueue()

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertTrue(reader.lookAhead?.engine === render.engine)
            XCTAssertTrue(render.engine.isRendering)
        }
    }

    /// Stopped speech keeps no look-ahead current: a change then queues no
    /// render, and the next Play chooses the next chapter afresh.
    func testChangesWhileStoppedQueueNoRender() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            reader.speechService.isSpeaking = false

            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))
            reader.settingsViewModel.punctuationPauseLevel = 3
            drainMainQueue()

            XCTAssertEqual(renders.requested.count, 1)
        }
    }

    /// Paused speech is still under way, so a change re-arms its look-ahead.
    func testChangesWhilePausedReArmTheLookAhead() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            reader.speechService.isPaused = true

            reader.toggleHeadingSkip(try XCTUnwrap(reader.headings.first { $0.text == "Market" }))

            XCTAssertEqual(renders.requested.count, 2)
            XCTAssertEqual(renders.requested.last?.request.signature, reader.currentRenderSignature(forChapterAt: 1))
        }
    }

    // MARK: - The lead before the look-ahead renders (audit C11)

    // The next chapter's speech is prepared as the current chapter starts,
    // but its audio is asked for only once the listening time left in the
    // current chapter falls within the lead (`LookAheadLead`). Each test
    // loads the first chapter's speech as starting it does, and moves the
    // cursor as spoken words and seeks move it.

    /// Short of the lead the reader holds the next chapter's speech and has
    /// asked for none of its audio.
    func testOffsetsShortOfTheLeadAskForNoRender() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)

            XCTAssertEqual(renders.requested.count, 0)
            XCTAssertNil(reader.lookAhead)
            XCTAssertNotNil(reader.lookAheadWait)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)
            for offset in [1, edge / 2, edge - 1] {
                reader.currentCharacterOffset = offset
                XCTAssertEqual(renders.requested.count, 0, "offset \(offset) of \(edge)")
            }
            XCTAssertNil(reader.lookAhead)
        }
    }

    /// Speech crossing into the lead asks for the next chapter's render,
    /// once, of exactly the speech prepared for it.
    func testCrossingTheLeadAsksForOneRender() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)
            reader.currentCharacterOffset = edge - 1
            XCTAssertEqual(renders.requested.count, 0)

            // Words go on being spoken through the lead to the chapter's end.
            for offset in [edge, edge + 1, edge + 400, edge + 5_000] {
                reader.currentCharacterOffset = offset
            }

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertNil(reader.lookAheadWait)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1)
            XCTAssertEqual(renders.requested.first?.request.text, reader.preparedSpeech(forChapterAt: 1)?.text)
        }
    }

    /// A seek that lands within the lead asks for the render, once.
    func testASeekIntoTheLeadAsksForOneRender() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)

            reader.navigateTo(chapterIndex: 0, characterOffset: edge + 200)

            XCTAssertEqual(reader.currentChapterIndex, 0)
            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1)
        }
    }

    /// A seek back out of the lead keeps the render, under way or made: it
    /// is not asked for again, and it still starts its chapter.
    func testASeekBackOutOfTheLeadKeepsTheRender() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)
            reader.navigateTo(chapterIndex: 0, characterOffset: edge + 200)
            let running = try XCTUnwrap(renders.startNext())

            reader.navigateTo(chapterIndex: 0, characterOffset: 10)
            XCTAssertTrue(reader.lookAhead?.engine === running.engine, "the seek back abandoned the render under way")
            renders.finishRunning()
            reader.navigateTo(chapterIndex: 0, characterOffset: 40)

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertTrue(reader.lookAhead?.engine === running.engine)
            XCTAssertTrue(running.engine.hasRenderedAudio)
            let start = finishChapter(reader)
            XCTAssertEqual(start.chapterIndex, 1)
            XCTAssertEqual(start.adoptedSignature, running.request.signature)
        }
    }

    /// A current chapter shorter than the lead renders the next at once, as
    /// every chapter once did.
    func testAChapterShorterThanTheLeadRendersTheNextAtOnce() throws {
        try withReader { reader, renders in
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
            reader.currentTransformation = speech.transformation
            reader.currentOffsetMap = speech.offsetMap

            startSpeakingSilently(reader)

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertNil(reader.lookAheadWait)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1)
        }
    }

    /// Speed is applied as audio plays, so a faster speed asks for nothing
    /// by itself: the next spoken word finds the lead reached sooner.
    func testAFasterSpeedReachesTheLeadSooner() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
            // Far short of the lead at the speed the test began with, and
            // within it at more than three times that speed.
            let offset = speech.text.utf16.count - 2 * (speech.text.utf16.count - edge)
            reader.currentCharacterOffset = offset
            XCTAssertEqual(renders.requested.count, 0)

            reader.speechService.wordsPerMinute *= 3.2
            XCTAssertEqual(renders.requested.count, 0)
            reader.currentCharacterOffset = offset + 1

            XCTAssertEqual(renders.requested.count, 1)
        }
    }

    /// A speed or pitch step in Settings reaches every playing reader
    /// (`applyLocalSpeechOverrides()`); one whose render still waits for the
    /// lead chooses nothing again, as one whose render is made does not.
    func testASpeedStepWhileTheRenderWaitsChoosesNothingAgain() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            _ = try startSpeakingLongChapterSilently(reader)
            let wait = try XCTUnwrap(reader.lookAheadWait)
            let choices = reader._lookAheadChoiceCountForTesting

            reader.applyLocalSpeechOverrides()
            reader.applyLocalSpeechOverrides()

            XCTAssertEqual(reader._lookAheadChoiceCountForTesting, choices)
            XCTAssertEqual(reader.lookAheadWait, wait)
            XCTAssertEqual(renders.requested.count, 0)
        }
    }

    /// A setting changed while the render waits asks for nothing either; the
    /// render asked for at the lead is of the speech as it is then.
    func testAChangeWhileTheRenderWaitsIsRenderedAtTheLead() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)

            reader.settingsViewModel.punctuationPauseLevel = 3
            drainMainQueue()
            XCTAssertEqual(renders.requested.count, 0)
            XCTAssertNotNil(reader.lookAheadWait)

            reader.currentCharacterOffset = edge + 1

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertEqual(renders.requested.first?.request.signature, reader.currentRenderSignature(forChapterAt: 1))
        }
    }

    /// A chapter left before its lead, as by a skip to the next chapter's
    /// end, starts the next chapter from its text: nothing was rendered.
    func testAChapterEndingBeforeTheLeadStartsTheNextFromItsText() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            _ = try startSpeakingLongChapterSilently(reader)
            let expected = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1))

            let start = finishChapter(reader)

            XCTAssertEqual(start.chapterIndex, 1)
            XCTAssertTrue(start.isSpeaking)
            XCTAssertNil(start.adoptedSignature)
            XCTAssertEqual(start.spokenText, expected.text)
        }
    }

    /// A phone that grows hot or short of memory after the wait began starts
    /// no render at the lead; the render goes on waiting, and starts at the
    /// first word after the phone has recovered.
    func testARenderRefusedAtTheLeadWaitsUntilItIsAllowed() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)
            var mayRender = false
            reader.mayRenderAhead = { mayRender }

            reader.currentCharacterOffset = edge + 1
            reader.currentCharacterOffset = edge + 50
            XCTAssertEqual(renders.requested.count, 0)
            XCTAssertNil(reader.lookAhead)
            XCTAssertEqual(reader.lookAheadWait?.wasHeldOff, true)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)

            mayRender = true
            reader.currentCharacterOffset = edge + 60

            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1)
        }
    }

    /// A phone hot as the chapter starts still chooses and prepares the
    /// next chapter, so that the lead finds it waiting.
    func testARefusalAsTheChapterStartsStillPreparesTheNextChapter() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            reader.mayRenderAhead = { false }
            let edge = try startSpeakingLongChapterSilently(reader)
            XCTAssertNotNil(reader.lookAheadWait)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)

            reader.mayRenderAhead = { true }
            reader.currentCharacterOffset = edge + 1

            XCTAssertEqual(renders.requested.count, 1)
        }
    }

    // MARK: - A long pause (audit C11)

    // A pause that lasts past `LongPauseWatch.delay` lets go of the
    // look-ahead's rendered audio and keeps its prepared speech; the resume
    // asks for the render again when the cursor is within the lead. The
    // tests elapse the watch by hand, and silence a resume before the main
    // run loop turns.

    /// A pause past the delay empties the look-ahead and keeps the speech
    /// prepared for it; nothing more is asked for while the pause lasts.
    func testAPausePastTheDelayLetsGoOfTheLookAheadAudioAndKeepsItsSpeech() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.renderNext()
            XCTAssertEqual(reader.lookAhead?.engine.hasRenderedAudio, true)

            reader.pause()
            XCTAssertTrue(reader.longPause.isWaiting)
            reader.longPause._elapseNowForTesting()

            XCTAssertNil(reader.lookAhead)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)
            XCTAssertNotNil(reader.lookAheadWait)
            // Paused, the cursor may still move, as a skip moves it.
            reader.currentCharacterOffset = 3
            XCTAssertEqual(renders.requested.count, 1)
            XCTAssertNil(reader.lookAhead)
        }
    }

    /// A render still under way when the pause grows long is abandoned, and
    /// installs nothing when it finishes.
    func testALongPauseAbandonsARenderStillRunning() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            let running = try XCTUnwrap(renders.startNext())

            reader.pause()
            reader.longPause._elapseNowForTesting()
            renders.finishRunning()

            XCTAssertNil(reader.lookAhead)
            XCTAssertFalse(running.engine.hasRenderedAudio)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)
        }
    }

    /// A resume after a long pause, with the cursor within the lead, asks
    /// for the render again at once. The resume's utterance goes to the
    /// recorder `withReader` gives every reader, not to the synthesizer.
    func testAResumeWithinTheLeadAfterALongPauseAsksAgain() throws {
        try withReader { reader, renders in
            XCTAssertNotNil(
                reader.speechService._directUtteranceRecorderForTesting,
                "withReader left direct speech to the synthesizer"
            )
            var handedOver = 0
            reader.speechService._directUtteranceRecorderForTesting = { _ in handedOver += 1 }
            defer { XCTAssertGreaterThanOrEqual(handedOver, 1, "the resume handed the recorder no utterance") }
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
            reader.currentTransformation = speech.transformation
            reader.currentOffsetMap = speech.offsetMap
            reader.speechService._setTextForTesting(speech.text)
            startSpeakingSilently(reader)
            renders.renderNext()
            reader.pause()
            reader.longPause._elapseNowForTesting()
            XCTAssertEqual(renders.requested.count, 1)

            reader.playOrResume()
            let requested = renders.requested.count
            let lookAheadChapter = reader.lookAhead?.chapterIndex
            let pauseStillCounts = reader.longPause.hasElapsed || reader.longPause.isWaiting
            // Silenced before the main run loop turns.
            reader.stop()

            XCTAssertEqual(requested, 2)
            XCTAssertEqual(lookAheadChapter, 1)
            XCTAssertFalse(pauseStillCounts)
            XCTAssertEqual(renders.requested.last?.request.signature, renders.requested.first?.request.signature)
        }
    }

    /// A resume after a long pause short of the lead asks for nothing: the
    /// render waits for the lead, as it did before the pause.
    func testAResumeShortOfTheLeadAfterALongPauseAsksForNothing() throws {
        try withReader(chapters: Self.longOpeningChapters) { reader, renders in
            let edge = try startSpeakingLongChapterSilently(reader)
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
            reader.speechService._setTextForTesting(speech.text)
            reader.pause()
            reader.longPause._elapseNowForTesting()

            reader.playOrResume()
            let requestedAtResume = renders.requested.count
            reader.currentCharacterOffset = edge + 1
            let requestedAtTheLead = renders.requested.count
            reader.stop()

            XCTAssertEqual(requestedAtResume, 0)
            XCTAssertEqual(requestedAtTheLead, 1)
        }
    }

    /// A quick pause and resume changes nothing: the look-ahead keeps its
    /// audio, nothing is asked for again, and the watch is over.
    func testAQuickPauseAndResumeChangesNothing() throws {
        try withReader { reader, renders in
            let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
            reader.currentTransformation = speech.transformation
            reader.currentOffsetMap = speech.offsetMap
            reader.speechService._setTextForTesting(speech.text)
            startSpeakingSilently(reader)
            renders.renderNext()
            let engine = try XCTUnwrap(reader.lookAhead?.engine)

            reader.pause()
            reader.playOrResume()
            let keptEngine = reader.lookAhead?.engine
            let isWatching = reader.longPause.isWaiting
            reader.stop()
            // The watch the resume ended has nothing left to elapse.
            reader.longPause._elapseNowForTesting()

            XCTAssertTrue(keptEngine === engine)
            XCTAssertTrue(engine.hasRenderedAudio)
            XCTAssertFalse(isWatching)
            XCTAssertFalse(reader.longPause.hasElapsed)
            XCTAssertEqual(renders.requested.count, 1)
        }
    }

    /// Stopping ends the watch too, so a pause that was stopped never lets
    /// go of anything later, and a second pause is watched afresh.
    func testStoppingEndsTheWatchOnThePause() throws {
        try withReader { reader, _ in
            startSpeakingSilently(reader)
            reader.pause()
            XCTAssertTrue(reader.longPause.isWaiting)

            reader.stop()

            XCTAssertFalse(reader.longPause.isWaiting)
            XCTAssertFalse(reader.longPause.hasElapsed)
        }
    }

    /// Play/Pause pressed while Where Am I? speaks leaves the book the
    /// announcement paused paused: that pause is watched like any other,
    /// and lets go of the look-ahead's audio when it has grown long.
    func testAPauseLeftByWhereAmIIsWatched() throws {
        try withReader { reader, renders in
            // The announcement goes to a recorder, never the synthesizer.
            reader._whereAmIUtteranceRecorderForTesting = { _ in }
            startSpeakingSilently(reader)
            renders.renderNext()

            reader.whereAmI()
            XCTAssertTrue(reader.isWhereAmISpeaking)
            XCTAssertTrue(reader.speechService.isPaused, "the announcement did not pause the book")
            XCTAssertFalse(reader.longPause.isWaiting, "an announcement of a few seconds is not a pause to watch")
            reader.togglePlayPause()

            XCTAssertFalse(reader.isWhereAmISpeaking)
            XCTAssertTrue(reader.speechService.isPaused)
            XCTAssertTrue(reader.longPause.isWaiting)
            reader.longPause._elapseNowForTesting()
            XCTAssertNil(reader.lookAhead)
            XCTAssertEqual(reader.chapterSpeechCache.lookAheadSpeech?.chapterIndex, 1)
        }
    }

    /// Speech that pauses itself, after a voice that would not start, is in
    /// a pause that is watched too.
    func testAPauseSpeechMadeItselfIsWatched() throws {
        try withReader { reader, _ in
            startSpeakingSilently(reader)
            reader.speechService.isPaused = true

            reader.showPlaybackPausedAfterStartStalls()

            XCTAssertTrue(reader.longPause.isWaiting)
        }
    }

    /// Speech that stopped itself, refused, is not paused, and nothing is
    /// watched.
    func testSpeechThatStoppedItselfIsNotWatched() throws {
        try withReader { reader, _ in
            startSpeakingSilently(reader)
            reader.speechService.isSpeaking = false

            reader.showPlaybackPausedAfterStartStalls()

            XCTAssertFalse(reader.longPause.isWaiting)
        }
    }

    /// A pause repeated while paused keeps the first pause's time.
    func testASecondPauseWhilePausedKeepsTheLongPause() throws {
        try withReader { reader, renders in
            startSpeakingSilently(reader)
            renders.renderNext()
            reader.pause()
            reader.longPause._elapseNowForTesting()

            reader.pause()

            XCTAssertTrue(reader.longPause.hasElapsed)
            XCTAssertNil(reader.lookAhead)
            XCTAssertEqual(renders.requested.count, 1)
        }
    }

    // MARK: - The speech service's own rendered audio

    // While it speaks a text directly, the speech service renders the same
    // text in the background and switches to that audio at the next seek or
    // resume. It switches only to audio of the text it is speaking, in the
    // current voice. Each test's direct speech goes to nothing
    // (`silenceDirectSpeechForTesting()`), so the synthesizer is never heard,
    // even should a stop be lost (B53), and its engine plays silence.

    /// Audio rendered from the text being spoken, in the current voice, is
    /// what a seek switches to.
    func testSeekingSwitchesToRenderedAudioOfTheSpeech() throws {
        try withSpeechService { speech in
            speech.speak(Self.spokenText)
            speech.audioEngine._installRenderedAudioForTesting(signature: Self.signature(of: speech))

            speech.seek(toCharOffset: 6)
            let switchedToRenderedAudio = !speech.usingDirectMode
            speech.stop()

            XCTAssertTrue(switchedToRenderedAudio)
        }
    }

    /// After another voice is chosen part-way through the text, a seek
    /// restarts direct speech, in the new voice, instead of switching to
    /// audio rendered in the old one.
    func testSeekingAfterAVoiceChangeContinuesDirectly() throws {
        try withSpeechService { speech in
            speech.speak(Self.spokenText)
            speech.audioEngine._installRenderedAudioForTesting(signature: Self.signature(of: speech))
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)

            speech.seek(toCharOffset: 6)
            let continuedDirectly = speech.usingDirectMode
            speech.stop()

            XCTAssertTrue(continuedDirectly)
        }
    }

    /// Audio of another text, such as a render that finished after it was
    /// abandoned could leave behind, is never switched to.
    func testSeekingNeverSwitchesToAnotherTextsAudio() throws {
        try withSpeechService { speech in
            speech.speak(Self.spokenText)
            speech.audioEngine._installRenderedAudioForTesting(
                signature: SpeechRenderRequest(text: "Lamps came on along the pier.", voice: speech.currentVoice).signature
            )

            speech.seek(toCharOffset: 6)
            let continuedDirectly = speech.usingDirectMode
            speech.stop()

            XCTAssertTrue(continuedDirectly)
        }
    }

    /// Resuming paused direct speech switches to audio of the speech.
    func testResumingSwitchesToRenderedAudioOfTheSpeech() throws {
        try withSpeechService { speech in
            speech.speak(Self.spokenText)
            speech.pause()
            speech.audioEngine._installRenderedAudioForTesting(signature: Self.signature(of: speech))

            speech.resume()
            let switchedToRenderedAudio = !speech.usingDirectMode
            speech.stop()

            XCTAssertTrue(switchedToRenderedAudio)
        }
    }

    /// Resuming after another voice was chosen continues directly, in the
    /// new voice, rather than in audio rendered in the old one.
    func testResumingAfterAVoiceChangeContinuesDirectly() throws {
        try withSpeechService { speech in
            speech.speak(Self.spokenText)
            speech.pause()
            speech.audioEngine._installRenderedAudioForTesting(signature: Self.signature(of: speech))
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)

            speech.resume()
            let continuedDirectly = speech.usingDirectMode
            speech.stop()

            XCTAssertTrue(continuedDirectly)
        }
    }

    // MARK: - A voice chosen while rendered audio is heard (B29)

    // On the iPhone a Play starts on rendered audio, so a voice chosen in
    // Settings reached an open reader only once the text had ended: the
    // engine played the old voice's audio. Speech now leaves that audio for
    // direct speech in the new voice, from the word the engine had reached.

    /// Speaks `text` and moves it onto silent rendered audio of the
    /// current voice at `offset`, as a Play does on the iPhone, so the engine
    /// holds the speech. The text's offsets are spread evenly over the
    /// audio's `seconds`, as a render's map spreads them, so the engine
    /// reports `offset` until a few milliseconds of it have played. Returns
    /// whether the engine took the speech.
    private func moveOntoRenderedAudio(
        _ speech: SpeechService, at offset: Int = 6, in text: String = spokenText, lasting seconds: Int = 5
    ) -> Bool {
        speech.speak(text)
        let engine = speech.audioEngine
        engine._installRenderedAudioForTesting(signature: Self.signature(of: speech, speaking: text), lasting: TimeInterval(seconds))
        let speechFrames = AVAudioFrameCount(seconds * 22_050)
        engine._configureFrameMapForTesting(
            [(charOffset: 0, frame: 0), (charOffset: text.utf16.count, frame: AVAudioFramePosition(speechFrames))],
            totalFrames: speechFrames
        )
        speech.seek(toCharOffset: offset)
        return !speech.usingDirectMode
    }

    /// Where "circled" begins in `spokenText`, and a place inside it.
    private static let circledStart = 6
    private static let insideCircled = 9
    /// Where "harbour" begins in `spokenText`, and a place inside it.
    private static let harbourStart = 18
    private static let insideHarbour = 20

    /// A voice chosen while rendered audio plays at a place inside a word
    /// speaks that word whole in the new voice: direct speech starts at the
    /// word's start, never at its second half ("cled").
    func testChoosingAVoiceInsideAWordWhilePlayingSpeaksTheWordWhole() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech, at: Self.insideCircled)
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()

            let continuedDirectly = speech.usingDirectMode
            let place = speech.currentCharOffset()
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(continuedDirectly)
            XCTAssertEqual(place, Self.circledStart)
        }
    }

    /// In Chinese, Japanese, and Thai, which put no spaces between their
    /// words, the new voice begins at the word the old one was in, playing
    /// or paused: nothing before it is said again, and none of it is left
    /// out. It said the paragraph again from its start (B81).
    func testANewVoiceBeginsAtTheWordReachedInTextWithoutSpaces() throws {
        for paragraph in UnspacedParagraph.all {
            let (word, range) = try XCTUnwrap(paragraph.words.max { $0.range.count < $1.range.count })
            for pausing in [false, true] {
                try withSpeechService { speech in
                    // A minute of audio, so no wait on a busy Mac plays past the word.
                    let onEngine = moveOntoRenderedAudio(speech, at: range.lowerBound + 1, in: paragraph.text, lasting: 60)
                    var said: [String] = []
                    speech._directUtteranceRecorderForTesting = { said.append($0.speechString) }
                    if pausing { speech.pause() }
                    speech.currentVoice = try anotherVoice(than: speech.currentVoice)
                    speech.settleVoiceChange()
                    if pausing { speech.resume() }
                    speech.stop()

                    XCTAssertTrue(onEngine)
                    let rest = (paragraph.text as NSString).substring(from: range.lowerBound)
                    XCTAssertEqual(said, [rest], "\(word), paused: \(pausing)")
                }
            }
        }
    }

    /// A voice chosen while a sleep fade holds the engine's mixer down waits
    /// for the fade, which direct speech would not follow, and reaches
    /// speech when the fade is cancelled.
    func testAVoiceChosenDuringASleepFadeReachesSpeechWhenTheFadeIsCancelled() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech)
            speech.setSleepTimerFadeVolume(0.5, duration: 30)
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()
            let waitedForTheFade = !speech.usingDirectMode

            speech.cancelSleepTimerFade()
            let continuedDirectly = speech.usingDirectMode
            let oldAudioLeft = speech.audioEngine.hasRenderedAudio
            let volume = speech.audioEngine.intendedVolume
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(waitedForTheFade)
            XCTAssertTrue(continuedDirectly)
            XCTAssertFalse(oldAudioLeft)
            XCTAssertEqual(volume, 1)
        }
    }

    /// A voice chosen while the engine stands stopped with speech still
    /// playing, as on the iPhone between a change of hardware format and
    /// the engine playing on, speaks on from the place last heard, the one
    /// the position poll published, not from where the engine's last play
    /// began.
    func testChoosingAVoiceWhileTheEngineStandsStoppedSpeaksOnFromThePlaceHeard() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech, at: Self.insideCircled)
            speech.publishRenderedPosition(Self.insideHarbour, generation: speech.positionGeneration)
            speech.audioEngine.stop()
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()

            let continuedDirectly = speech.usingDirectMode
            let place = speech.currentCharOffset()
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(continuedDirectly)
            XCTAssertEqual(place, Self.harbourStart)
        }
    }

    /// The engine's estimate of a place, taken to the start of the word it
    /// stands for: inside a word, that word's start; on the space before a
    /// word, as frames rounded down leave it, the word after; at the ends,
    /// the ends.
    func testAnEstimatedPlaceIsTakenToTheStartOfItsWord() {
        let text = Self.spokenText
        XCTAssertEqual(SpeechService.wordStart(around: Self.insideCircled, in: text), Self.circledStart)
        XCTAssertEqual(SpeechService.wordStart(around: Self.circledStart, in: text), Self.circledStart)
        XCTAssertEqual(SpeechService.wordStart(around: Self.circledStart - 1, in: text), Self.circledStart)
        XCTAssertEqual(SpeechService.wordStart(around: 0, in: text), 0)
        XCTAssertEqual(SpeechService.wordStart(around: -3, in: text), 0)
        XCTAssertEqual(SpeechService.wordStart(around: text.utf16.count, in: text), text.utf16.count)
        XCTAssertEqual(SpeechService.wordStart(around: 4, in: "wall   "), 7)
        XCTAssertEqual(SpeechService.wordStart(around: 2, in: ""), 0)
    }

    /// The same while paused: Play speaks the word whole, from its start.
    func testChoosingAVoiceInsideAWordWhilePausedResumesAtTheWordsStart() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech, at: Self.insideCircled)
            speech.pause()
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()

            let place = speech.currentCharOffset()
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertEqual(place, Self.circledStart)
        }
    }

    /// A voice chosen while rendered audio plays carries speech on directly,
    /// in the new voice, with no rendered audio of the old one left.
    func testChoosingAVoiceWhilePlayingRenderedAudioContinuesDirectly() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech)
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()

            let continuedDirectly = speech.usingDirectMode
            let oldAudioLeft = speech.audioEngine.hasRenderedAudio
            let stillSpeaking = speech.isSpeaking && !speech.isPaused
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(continuedDirectly)
            XCTAssertFalse(oldAudioLeft)
            XCTAssertTrue(stillSpeaking)
        }
    }

    /// A voice chosen while rendered audio is paused keeps the pause and the
    /// place, the word paused at ("circled", where the engine was moved to,
    /// though its estimate may stand on the space before it), and Play then
    /// speaks directly in the new voice instead of resuming the old voice's
    /// audio.
    func testChoosingAVoiceWhilePausedOnRenderedAudioResumesDirectly() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech)
            speech.pause()
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)
            speech.settleVoiceChange()

            let stayedPaused = speech.isPaused
            let placeAfter = speech.currentCharOffset()
            let resumed = speech.resume()
            let resumedDirectly = speech.usingDirectMode
            let oldAudioLeft = speech.audioEngine.hasRenderedAudio
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(stayedPaused)
            XCTAssertEqual(placeAfter, Self.circledStart)
            XCTAssertTrue(resumed)
            XCTAssertTrue(resumedDirectly)
            XCTAssertFalse(oldAudioLeft)
        }
    }

    /// The same voice assigned again, as the reader does each time any
    /// setting changes, leaves rendered audio playing.
    func testAssigningTheSameVoiceKeepsTheRenderedAudioPlaying() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech)
            let sameVoice = try XCTUnwrap(speech.currentVoice.flatMap { AVSpeechSynthesisVoice(identifier: $0.identifier) })
            speech.currentVoice = sameVoice
            speech.settleVoiceChange()

            let stillOnEngine = !speech.usingDirectMode && speech.audioEngine.hasRenderedAudio
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(stillOnEngine)
        }
    }

    /// A Play in the same turn of the main queue as the choice, before the
    /// choice is settled, speaks directly in the new voice instead of
    /// resuming the old voice's paused audio.
    func testPlayInTheTurnOfTheChoiceResumesDirectly() throws {
        try withSpeechService { speech in
            let onEngine = moveOntoRenderedAudio(speech)
            speech.pause()
            speech.currentVoice = try anotherVoice(than: speech.currentVoice)

            let resumed = speech.resume()
            let resumedDirectly = speech.usingDirectMode
            let oldAudioLeft = speech.audioEngine.hasRenderedAudio
            speech.stop()

            XCTAssertTrue(onEngine)
            XCTAssertTrue(resumed)
            XCTAssertTrue(resumedDirectly)
            XCTAssertFalse(oldAudioLeft)
        }
    }

    /// A change in Settings, a speed step say, to a reader whose book has a
    /// voice of its own: `reloadSettings()` gives speech the global voice,
    /// and the reader gives it the book's again in the same turn
    /// (`applyLocalSpeechOverrides()`). The audio rendered in the book's
    /// voice plays on; it was once left for direct speech in the global
    /// voice, which spoke the next thousand characters in it.
    func testTheGlobalVoiceGivenAndTakenBackInOneTurnKeepsTheRenderedAudioPlaying() throws {
        let preferences = makeSandboxedPreferences("pre-rendered-speech.book-voice")
        let speech = SpeechService(userDefaults: preferences)
        speech.silenceDirectSpeechForTesting()
        defer { speech.stop() }
        let booksVoice = try XCTUnwrap(speech.currentVoice)
        preferences.set(try anotherVoice(than: booksVoice).identifier, forKey: "selectedVoiceID")
        let onEngine = moveOntoRenderedAudio(speech)

        speech.reloadSettings()
        let tookTheGlobalVoice = speech.currentVoice?.identifier != booksVoice.identifier
        speech.currentVoice = booksVoice
        speech.settleVoiceChange()

        let stillOnEngine = !speech.usingDirectMode && speech.audioEngine.hasRenderedAudio
        speech.stop()

        XCTAssertTrue(onEngine)
        XCTAssertTrue(tookTheGlobalVoice, "reloadSettings() gives speech the global voice first")
        XCTAssertTrue(stillOnEngine)
    }

    // MARK: - Fixtures

    /// When a setting changes relative to the look-ahead render.
    private enum ChangeTiming: String, CaseIterable, CustomStringConvertible {
        case whileRendering = "while rendering"
        case afterRendering = "after rendering"

        var description: String { rawValue }
    }

    /// Respells "harbour", which the next chapter says twice.
    private static let harbourSpelling = SubstitutionRule(
        name: "Harbour spelling",
        pattern: "harbour",
        replacement: "harbor"
    )

    /// Replaces a word only the next chapter contains.
    private static let seabirdsForGulls = SubstitutionRule(
        name: "Seabirds",
        pattern: "Gulls",
        replacement: "Seabirds"
    )

    /// Replaces a word only the first chapter, the one being spoken, contains.
    private static let pierForQuay = SubstitutionRule(
        name: "Pier",
        pattern: "quay",
        replacement: "pier"
    )

    /// What the speech service tests speak.
    private static let spokenText = "Gulls circled the harbour wall."

    /// The signature of `text` rendered in `speech`'s current voice.
    private static func signature(of speech: SpeechService, speaking text: String = spokenText) -> SpeechRenderSignature {
        SpeechRenderRequest(text: text, voice: speech.currentVoice).signature
    }

    /// Run `body` with a speech service whose global speed, pitch, and voice
    /// come from a private store in the sandbox, and whose direct speech goes
    /// to nothing, then stop it. The store is emptied when the test ends.
    private func withSpeechService(_ body: (SpeechService) throws -> Void) throws {
        let speech = SpeechService(userDefaults: makeSandboxedPreferences("pre-rendered-speech.service"))
        speech.silenceDirectSpeechForTesting()
        defer { speech.stop() }
        try body(speech)
    }

    /// Let the main queue run what is queued on it, and what that queues in
    /// turn: the reader hears of changes made in other models there.
    private func drainMainQueue() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    /// Check that `change`, made while the next chapter renders ahead,
    /// abandons that render and queues exactly one render of the chapter's
    /// current speech, however many notices of the change arrive.
    ///
    /// Substitution rule `harbourSpelling` applies throughout.
    ///
    /// - Parameters:
    ///   - chapters: The book's chapters; the second is rendered ahead.
    ///   - skippedHeadings: Sections skipped before playback begins.
    ///   - change: Changes one setting, as the listener would.
    private func assertChangeReArmsTheLookAheadOnce(
        chapters: [Chapter] = PreRenderedSpeechInvalidationTests.harbourChapters,
        skipping skippedHeadings: Set<String> = [],
        file: StaticString = #filePath,
        line: UInt = #line,
        _ change: (ReaderViewModel) throws -> Void
    ) throws {
        try withReader(
            chapters: chapters,
            skipping: skippedHeadings,
            substitutions: [Self.harbourSpelling]
        ) { reader, renders in
            startSpeakingSilently(reader)
            let staleRender = try XCTUnwrap(renders.startNext(), file: file, line: line)

            try change(reader)
            drainMainQueue()

            XCTAssertEqual(renders.requested.count, 2, "renders queued in all", file: file, line: line)
            XCTAssertFalse(staleRender.engine.isRendering, "the stale render is abandoned", file: file, line: line)
            let rearmed = try XCTUnwrap(renders.requested.last, file: file, line: line)
            XCTAssertTrue(reader.lookAhead?.engine === rearmed.engine, file: file, line: line)
            XCTAssertEqual(reader.lookAhead?.chapterIndex, 1, file: file, line: line)
            XCTAssertEqual(
                rearmed.request.signature,
                reader.currentRenderSignature(forChapterAt: 1),
                file: file,
                line: line
            )
        }
    }

    /// An installed voice other than `current`; the test is skipped on a Mac
    /// with a single voice.
    private func anotherVoice(than current: AVSpeechSynthesisVoice?) throws -> AVSpeechSynthesisVoice {
        let currentIdentifier = current?.identifier
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.identifier != currentIdentifier }) else {
            throw XCTSkip("Changing voices needs a second installed voice")
        }
        return voice
    }

    /// Check the acceptance scenario for one setting that shapes the audio:
    /// hold the look-ahead render, apply `change` while it runs or after it
    /// finished, end the chapter, and require that the audio rendered before
    /// the change is not played and that the next chapter starts from its
    /// current text with the offsets of its prepared speech.
    ///
    /// Substitution rule `harbourSpelling` applies throughout.
    ///
    /// - Parameters:
    ///   - timing: Whether `change` is applied while the render runs or once
    ///     it has finished.
    ///   - chapters: The book's chapters; the second is rendered ahead.
    ///   - skippedHeadings: Sections skipped before playback begins.
    ///   - change: Changes one setting, as the listener would.
    private func assertStaleLookAheadIsNotPlayed(
        when timing: ChangeTiming,
        chapters: [Chapter] = PreRenderedSpeechInvalidationTests.harbourChapters,
        skipping skippedHeadings: Set<String> = [],
        file: StaticString = #filePath,
        line: UInt = #line,
        _ change: (ReaderViewModel) throws -> Void
    ) throws {
        try withReader(
            chapters: chapters,
            skipping: skippedHeadings,
            substitutions: [Self.harbourSpelling]
        ) { reader, renders in
            startSpeakingSilently(reader)
            let staleRender = try XCTUnwrap(renders.startNext(), file: file, line: line)
            if timing == .afterRendering {
                renders.finishRunning()
            }
            try change(reader)
            if timing == .whileRendering {
                renders.finishRunning()
            }
            XCTAssertNotEqual(
                reader.currentRenderSignature(forChapterAt: 1),
                staleRender.request.signature,
                "\(timing): the change should alter the next chapter's audio",
                file: file,
                line: line
            )
            let current = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1), file: file, line: line)

            let start = finishChapter(reader)

            XCTAssertEqual(start.chapterIndex, 1, "\(timing)", file: file, line: line)
            XCTAssertTrue(start.isSpeaking, "\(timing)", file: file, line: line)
            XCTAssertNil(
                start.adoptedSignature,
                "\(timing): audio rendered before the change was played",
                file: file,
                line: line
            )
            XCTAssertEqual(start.spokenText, current.text, "\(timing)", file: file, line: line)
            XCTAssertEqual(start.offsetMap, current.offsetMap, "\(timing)", file: file, line: line)
        }
    }

    /// Three chapters made of headed sections. The middle one, the first
    /// chapter's look-ahead, has sentence and comma punctuation for the pause
    /// levels and a word for a substitution rule to replace.
    private static let harbourChapters: [Chapter] = [
        chapter(sections: [
            ("Departure", "The ferry left the quay at noon."),
            ("Crossing", "Spray rose over the bow."),
        ]),
        chapter(sections: [
            ("Harbour", "Gulls circled the harbour wall. Then rain came, briefly."),
            ("Market", "Fish sold out by nine."),
        ]),
        chapter(sections: [("Evening", "Lamps came on along the pier.")]),
    ]

    /// `harbourChapters` with a separator line of seven asterisks closing
    /// the middle chapter's first section, for the repeated-symbol settings
    /// to rewrite in the chapter rendered ahead.
    private static let separatorChapters: [Chapter] = [
        harbourChapters[0],
        chapter(sections: [
            ("Harbour", "Gulls circled the harbour wall. Then rain came, briefly.\n\n* * * * * * *"),
            ("Market", "Fish sold out by nine."),
        ]),
        harbourChapters[2],
    ]

    /// `harbourChapters` behind an opening chapter long enough to play for
    /// well over the look-ahead's lead at any speed the tests use.
    private static let longOpeningChapters: [Chapter] = [
        chapter(sections: [
            ("Passage", String(repeating: "The ferry held its course across the grey water. ", count: 1_400)),
        ]),
        harbourChapters[1],
        harbourChapters[2],
    ]

    /// Put `reader` in the state of speaking its first chapter with that
    /// chapter's speech loaded, as starting it loads it, so the look-ahead's
    /// lead is measured over it, and choose the look-ahead.
    ///
    /// - Returns: The first offset of the chapter that is within the lead
    ///   for the next chapter at the reader's speed now.
    private func startSpeakingLongChapterSilently(_ reader: ReaderViewModel) throws -> Int {
        let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 0))
        let next = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 1))
        reader.currentTransformation = speech.transformation
        reader.currentOffsetMap = speech.offsetMap
        startSpeakingSilently(reader)
        let unitsPerSecond = reader.speechService.wordsPerMinute * LookAheadLead.assumedUnitsPerWord / 60
        let leadUnits = Int(LookAheadLead.lead(forNextChapterOfLength: next.text.utf16.count) * unitsPerSecond)
        let edge = speech.text.utf16.count - leadUnits
        // The fixture is only of use while the lead begins well inside it.
        XCTAssertGreaterThan(edge, speech.text.utf16.count / 2, "the opening chapter is too short for the lead")
        return edge
    }

    /// A chapter made of sections that each start with a level-one heading,
    /// with heading offsets measured from the assembled text.
    private static func chapter(sections: [(heading: String, body: String)]) -> Chapter {
        var text = ""
        var headings: [Heading] = []
        for section in sections {
            if !text.isEmpty { text += "\n\n" }
            headings.append(Heading(level: 1, text: section.heading, characterOffset: text.utf16.count))
            text += "\(section.heading)\n\n\(section.body)"
        }
        return Chapter(title: sections.first?.heading ?? "", text: text, headings: headings)
    }

    /// Run `body` with a loaded, in-memory text reader over `chapters`, whose
    /// look-ahead renders wait in the `HeldRenderQueue` passed alongside it,
    /// then close the reader and remove its preferences and config file.
    ///
    /// Preferences live in a private suite mirrored to a config file of the
    /// test's own, and the reader posts and observes on its own notification
    /// center, so a setting a test changes never reaches the user's settings
    /// or the running app. VoiceOver announcements are recorded instead of
    /// spoken.
    ///
    /// - Parameters:
    ///   - chapters: The book's chapters, in reading order.
    ///   - skippedHeadings: Text of every heading whose section is skipped.
    ///   - punctuationPauseLevel: The global punctuation pause level.
    ///   - substitutions: The reader's text substitution rules.
    private func withReader(
        chapters: [Chapter] = PreRenderedSpeechInvalidationTests.harbourChapters,
        skipping skippedHeadings: Set<String> = [],
        punctuationPauseLevel: Double = 0,
        substitutions: [SubstitutionRule] = [],
        _ body: (ReaderViewModel, HeldRenderQueue) throws -> Void
    ) throws {
        let defaults = makeSandboxedPreferences("pre-rendered-speech")
        defaults.set(punctuationPauseLevel, forKey: SettingsPolicy.punctuationPauseLevel.key)
        let configFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("pre-rendered-speech-\(UUID().uuidString).json")
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: defaults,
            configService: makeConfigService(fileURL: configFile)
        )

        let content = DocumentContent(title: "Tide Tables", author: "Test Author", chapters: chapters)
        // A unique missing path keeps the reader's own loader from replacing
        // this content or sharing persisted state with another fixture.
        var book = Book(
            title: "Tide Tables",
            format: .txt,
            filePath: "/tmp/\(UUID().uuidString)-tide-tables.txt",
            md5Hash: UUID().uuidString
        )
        book.skippedHeadingIDs = content.allHeadings
            .filter { skippedHeadings.contains($0.text) }
            .map(\.id)
        let library = LibraryViewModel()
        library.library = Library(books: [book])

        let renders = HeldRenderQueue()
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: settings,
            substitutionService: TextSubstitutionService(rules: substitutions),
            notificationCenter: NotificationCenter(),
            renderScheduler: renders
        )
        reader.content = content
        reader.isLoading = false
        // Direct speech goes nowhere: a resume or a chapter's start hands
        // its utterance to this recorder, never to the synthesizer, so no
        // test depends on stopping speech before the run loop turns.
        reader.speechService._directUtteranceRecorderForTesting = { _ in }
        defer {
            reader.close()
            try? FileManager.default.removeItem(at: configFile)
        }
        try recordingAnnouncements {
            try body(reader, renders)
        }
    }

    /// Put `reader` in the state of speaking its first chapter without the
    /// synthesizer: its speech counts as active, and the chapter after it is
    /// chosen and queued to render ahead, as starting a chapter does.
    private func startSpeakingSilently(_ reader: ReaderViewModel) {
        reader.speechService.isSpeaking = true
        reader.preRenderNextChapter()
    }

    /// What the reader started when a chapter ended.
    private struct ChapterStart {
        /// The chapter that began.
        let chapterIndex: Int
        /// The text the speech service was given for it.
        let spokenText: String?
        /// The reader's map between that text and the chapter's own text.
        let offsetMap: ComposedOffsetMap?
        /// The signature of the pre-rendered audio the speech service adopted
        /// to play the chapter, or nil when the chapter began without any.
        let adoptedSignature: SpeechRenderSignature?
        /// Whether speech was active once the chapter began.
        let isSpeaking: Bool
        /// The time-pitch unit's rate and pitch, in cents, applied to that
        /// audio as it plays.
        let playbackRate: Float
        let playbackPitchCents: Float
    }

    /// End the chapter being spoken the way the speech service reports it,
    /// record what the reader started next, and silence it before the main
    /// run loop turns, so the synthesizer is never heard. Advancing the
    /// playback generation also keeps queued renders from starting.
    private func finishChapter(_ reader: ReaderViewModel) -> ChapterStart {
        reader.speechService.stop()
        reader.speechService.onUtteranceFinished?()
        let start = ChapterStart(
            chapterIndex: reader.currentChapterIndex,
            spokenText: reader.currentTransformation?.modifiedText,
            offsetMap: reader.currentOffsetMap,
            adoptedSignature: reader.speechService.audioEngine.renderedSignature,
            isSpeaking: reader.speechService.isSpeaking,
            playbackRate: reader.speechService.audioEngine.playbackRate,
            playbackPitchCents: reader.speechService.audioEngine.playbackPitchCents
        )
        reader.stop()
        reader.chapterPlaybackGeneration += 1
        return start
    }
}

// MARK: - Test doubles

/// Stands in for the shared render queue: it keeps every look-ahead render
/// the reader asks for until the test lets it start and finish, and renders
/// nothing itself.
///
/// Turns follow the shared queue's rules. When a render's turn comes it
/// starts only if it is still wanted, and otherwise reports failure without
/// starting. A finished render installs stand-in audio carrying its request's
/// signature, as a real render records it, unless its engine abandoned it
/// (`cancelRender`); it reports success only if it produced audio and is
/// still wanted when it finishes.
@MainActor
final class HeldRenderQueue: SpeechRenderScheduling {
    /// One render the reader asked for.
    struct Render {
        let request: SpeechRenderRequest
        let engine: AudioEngineService
        let shouldStart: @MainActor @Sendable () -> Bool
        let completion: @MainActor @Sendable (Bool) -> Void
    }

    /// Every render asked for, oldest first, whether or not it has run.
    private(set) var requested: [Render] = []
    /// Renders waiting for their turn, oldest first.
    private var waiting: [Render] = []
    /// The render that has started and not yet finished.
    private(set) var running: Render?

    /// Keep the render until the test gives it a turn.
    func render(
        _ request: SpeechRenderRequest,
        engine: AudioEngineService,
        shouldStart: @escaping @MainActor @Sendable () -> Bool,
        completion: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let render = Render(request: request, engine: engine, shouldStart: shouldStart, completion: completion)
        requested.append(render)
        waiting.append(render)
    }

    /// Give waiting renders their turns, oldest first, until one starts. A
    /// render no longer wanted reports failure and passes its turn on.
    ///
    /// - Returns: The render now running, or nil when none was still wanted.
    @discardableResult
    func startNext() -> Render? {
        XCTAssertNil(running, "The shared queue runs one render at a time")
        while !waiting.isEmpty {
            let render = waiting.removeFirst()
            guard render.shouldStart() else {
                render.completion(false)
                continue
            }
            // A real engine reports it is rendering until it finishes or its
            // render is abandoned, which clears this.
            render.engine.isRendering = true
            running = render
            return render
        }
        return nil
    }

    /// Finish the running render.
    ///
    /// - Parameter succeeding: Whether the synthesizer produced audio.
    func finishRunning(succeeding: Bool = true) {
        guard let render = running else {
            XCTFail("No render is running")
            return
        }
        running = nil
        let wasAbandoned = !render.engine.isRendering
        render.engine.isRendering = false
        let producedAudio = succeeding && !wasAbandoned
        if producedAudio {
            render.engine._installRenderedAudioForTesting(signature: render.request.signature)
        }
        render.completion(render.shouldStart() && producedAudio)
    }

    /// Start the oldest render still wanted and finish it successfully.
    func renderNext() {
        guard startNext() != nil else { return }
        finishRunning()
    }
}
