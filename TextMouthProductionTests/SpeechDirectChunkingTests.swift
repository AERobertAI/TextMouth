import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthExport

/// Direct speech hands the synthesizer a short first chunk, so the first
/// word comes quickly, and queues each next chunk as the one before it
/// starts, so the synthesizer goes straight on (PERF06). Every callback is
/// still checked against the utterance it is for.
///
/// The speech services here hand their utterances to a recorder standing in
/// for the synthesizer, and the tests deliver the synthesizer's callbacks
/// themselves, so nothing is heard. Their texts are longer than the render
/// limit, so nothing is rendered either. Their watchdogs never tick, unless
/// a test gives them timers it ticks by hand (`ManualWatchdogTimers`), so
/// no test waits for one. Only the benchmarks use the synthesizer, muted
/// or into memory.
@MainActor
final class SpeechDirectChunkingTests: XCTestCase {

    // MARK: - Chunks

    /// The first chunk holds about a thousand UTF-16 units and ends after a
    /// whole word; a text no longer than that is one chunk.
    func testTheFirstChunkIsShortAndEndsAfterAWord() {
        let text = Self.longText
        let chunk = DirectSpeechChunk.starting(at: 0, in: text, maximumLength: SpeechService.directModeFirstChunkSize)

        XCTAssertTrue(chunk.isPartial)
        XCTAssertGreaterThanOrEqual(chunk.end, SpeechService.directModeFirstChunkSize)
        XCTAssertLessThan(chunk.end, SpeechService.directModeFirstChunkSize + 40, "only the word cut is added")
        XCTAssertTrue(text[text.index(atUTF16Offset: chunk.end)].isWhitespace)

        let short = "Lamps came on along the pier."
        XCTAssertEqual(
            DirectSpeechChunk.starting(at: 0, in: short, maximumLength: SpeechService.directModeFirstChunkSize),
            DirectSpeechChunk(start: 0, end: short.utf16.count, isPartial: false)
        )
    }

    /// Chinese, Japanese, and Thai write no spaces between words. Their first
    /// chunk is as short as any other's, ends between two words with the
    /// marks that close one, and the next goes on from there (B164).
    func testTheFirstChunkIsShortWhereNoSpacesDivideWords() {
        for sample in ["老周推船下水。他没有回答。", "彼は駅へ行きました。それから帰りました。", "ฉันรักประเทศไทยและภาษาไทย"] {
            let text = String(repeating: sample, count: 400)
            let chunk = DirectSpeechChunk.starting(at: 0, in: text, maximumLength: SpeechService.directModeFirstChunkSize)

            XCTAssertTrue(chunk.isPartial, sample)
            XCTAssertGreaterThanOrEqual(chunk.end, SpeechService.directModeFirstChunkSize, sample)
            XCTAssertLessThan(chunk.end, SpeechService.directModeFirstChunkSize + 40, sample)
            let rest = text[text.index(atUTF16Offset: chunk.end)...]
            XCTAssertFalse(rest.first.map { "。，、」".contains($0) } == true, "a mark begins the next chunk: \(sample)")
        }
    }

    /// Wherever the limit falls in Chinese, Japanese, or Thai, the chunk ends
    /// where a voice pauses: never inside a character of several code points,
    /// a number, or a word's reading in brackets, nor between a noun and its
    /// particle (B164).
    func testAChunkEndsWithItsPhraseWhereNoSpacesDivideWords() {
        let phrases = [
            ["漢字（かんじ）", "を読む人は、", "東京（とうきょう）", "へ行く。", "「はい！」", "と彼は言った。"],
            ["𠮷野家で葛\u{E0100}飾の人が、", "👨‍👩‍👧と食べた。", "か\u{309A}き\u{309A}くは、", "ジョン・スミスさんは来ない。"],
            ["老周推船下水。", "“你去哪儿？”", "价格是３．１４元，", "或者3.14元。", "他写了example.org，", "天黑了。"],
            ["ฉันรักประเทศไทยและภาษาไทย", " ฝนตกหนักมากในคืนนั้น", " แม่น้ำสูงขึ้น"],
        ]
        for parts in phrases {
            let text = parts.joined()
            let ends = parts.indices.map { parts[...$0].joined().utf16.count }
            for start in 0..<text.utf16.count {
                let chunk = DirectSpeechChunk.starting(at: start, in: text, maximumLength: 3)
                XCTAssertTrue(ends.contains(chunk.end), "from \(start), “\(chunk.words(of: text))” ends inside a phrase of \(text)")
            }
        }
    }

    /// Chunk after chunk, from any offset, a text is spoken whole and in
    /// order: each chunk begins where the one before ended, ends after a
    /// word or at the text's end, and together they hold the rest of the
    /// text exactly, emoji and combining marks included.
    func testChunksTileTheTextExactly() throws {
        var random = BenchmarkProse(seed: 0xC4_0C5)
        for trial in 0..<200 {
            let text = (0..<(50 + random.roll(400))).map { _ in Self.alphabet[random.roll(Self.alphabet.count)] }.joined()
            let first = random.roll(60) + 1
            let later = random.roll(200) + 1
            var offset = random.roll(text.utf16.count)
            let label = "trial \(trial), first \(first), later \(later), from \(offset): \(text.debugDescription)"
            let startIndex = text.index(atUTF16Offset: offset)
            var spoken = ""
            var maximumLength = first

            var steps = 0
            while true {
                steps += 1
                let chunk = DirectSpeechChunk.starting(at: offset, in: text, maximumLength: maximumLength)
                XCTAssertEqual(chunk.start, text.utf16Offset(of: text.index(atUTF16Offset: offset)), label)
                XCTAssertTrue(
                    chunk.end == text.utf16.count || text[text.index(atUTF16Offset: chunk.end)].isWhitespace,
                    label
                )
                spoken += chunk.words(of: text)
                guard chunk.isPartial, chunk.end < text.utf16.count, steps < 1_000 else { break }
                offset = chunk.end
                maximumLength = later
            }
            XCTAssertTrue(haveIdenticalBytes(spoken, String(text[startIndex...])), label)
        }
    }

    /// At the old chunk size, a chunk is exactly the one direct speech cut
    /// before PERF06, from every offset of a generated chapter.
    func testAChunkIsCutAsBeforeAtTheOldSize() {
        var prose = BenchmarkProse(seed: 59)
        let text = prose.text(utf16Length: 30_000)
        var random = BenchmarkProse(seed: 61)
        for _ in 0..<300 {
            let offset = random.roll(text.utf16.count + 10)
            let expected = legacyChunk(of: text, from: offset, chunkSize: SpeechService.directModeChunkSize)
            let chunk = DirectSpeechChunk.starting(at: offset, in: text, maximumLength: SpeechService.directModeChunkSize)

            XCTAssertEqual(chunk.start, expected.start, "from \(offset)")
            XCTAssertEqual(chunk.end, expected.end, "from \(offset)")
            XCTAssertEqual(chunk.isPartial, expected.chunked, "from \(offset)")
            XCTAssertTrue(haveIdenticalBytes(chunk.words(of: text), expected.text), "from \(offset)")
        }
    }

    // MARK: - Queueing

    /// A background callback can release the last reference. The start
    /// watchdog used to be cancelled and the keeper stopped on that thread.
    func testSpeechReleasedOffMainEndsItsWatchdogOnMain() async throws {
        let timers = ManualWatchdogTimers()
        // A lookup of its own, which has answered: the shared one tells every speech service of a late voice, whichever test asked for it.
        let lookup = VoiceLookup(deadline: 5) { _ in nil }
        let holder = autoreleasepool {
            let (speech, _) = makeDirectSpeech(watchdogTimers: timers, lookup: lookup)
            speech.speak(Self.longText)
            return OSAllocatedUnfairLock<SpeechService?>(initialState: speech)
        }
        let timer = try XCTUnwrap(timers.running.first)
        // What the start has left on the main queue holds speech while it runs, and would be its last holder.
        await waitForMainQueueTurnAsync()
        let releasedOffMain = await OffMainWork.run {
            holder.withLock { value in
                // A strong capture here would move the final release.
                let released = { [weak speech = value] in speech == nil }
                value = nil
                return released() && !Thread.isMainThread
            }
        }
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(releasedOffMain, "The test did not free speech on the worker")
        XCTAssertEqual(timer.cancelledOnMainThread, true)
    }

    /// A voice that arrives while the system voice speaks must get the next
    /// words. There used to be another 5,000 units already in the queue.
    func testALateVoiceTakesOverAtTheEndOfTheShortPassageWithoutLosingAWord() throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let service = GatedVoiceService(naming: voice)
        defer { service.answer() }
        let lookup = VoiceLookup(deadline: 0, askService: service.ask)
        let defaults = makeSandboxedPreferences("LateSavedVoice")
        defaults.set(voice.identifier, forKey: "selectedVoiceID")
        let (speech, recorder) = makeDirectSpeech(defaults: defaults, lookup: lookup)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        XCTAssertEqual(recorder.utterances.count, 1, "A long passage was queued in the system voice")
        XCTAssertLessThan(first.speechString.utf16.count, 250, "The temporary voice took a full first passage")

        service.answer()
        XCTAssertTrue(eventually(within: 5) { speech.currentVoice === voice })
        report(finish: first, to: speech)
        let second = try handedOver(1, by: recorder)
        XCTAssertEqual(second.voice?.identifier, voice.identifier)
        let both = first.speechString + second.speechString
        XCTAssertEqual(both, String(Self.longText.prefix(both.count)))
        report(start: second, to: speech)
        XCTAssertEqual(recorder.utterances.count, 3, "The ordinary queue did not resume")
    }

    /// Two late answers of "none" send no notification. The next passage
    /// must still regain its usual length and queue a successor (FU32).
    func testTwoMissingVoicesEndTheWaitAndRestoreTheOrdinaryQueue() throws {
        let service = GatedVoiceService(naming: nil)
        defer { service.answer() }
        let lookup = VoiceLookup(deadline: 0, askService: service.ask)
        let defaults = makeSandboxedPreferences("AbsentVoices")
        defaults.set("missing.voice", forKey: "selectedVoiceID")
        let (speech, recorder) = makeDirectSpeech(defaults: defaults, lookup: lookup)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        XCTAssertEqual(recorder.utterances.count, 1)

        service.answer()
        XCTAssertTrue(eventually(within: 5) {
            service.questions.count == 2 && speech.openingChunkSize == SpeechService.directModeFirstChunkSize
        })
        report(finish: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let next = chunk(at: first.speechString.utf16.count, size: SpeechService.directModeFirstChunkSize)
        XCTAssertEqual(second.speechString, next.words(of: Self.longText))
        report(start: second, to: speech)
        let third = try handedOver(2, by: recorder)
        XCTAssertEqual(third.speechString, chunk(at: next.end, size: SpeechService.directModeChunkSize).words(of: Self.longText))
    }

    /// Speech hands over the short first chunk, and the next chunk as soon
    /// as the first starts, once however often its start is reported.
    func testTheNextChunkIsQueuedWhenTheFirstStarts() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }

        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        let firstChunk = chunk(at: 0, size: SpeechService.directModeFirstChunkSize)
        XCTAssertEqual(first.speechString, firstChunk.words(of: Self.longText))
        XCTAssertEqual(recorder.utterances.count, 1)

        report(start: first, to: speech)
        report(start: first, to: speech)

        XCTAssertEqual(recorder.utterances.count, 2)
        let second = try handedOver(1, by: recorder)
        XCTAssertEqual(second.speechString, chunk(at: firstChunk.end, size: SpeechService.directModeChunkSize).words(of: Self.longText))
    }

    /// When a chunk ends, the queued chunk speaks on without anything new
    /// handed over, its words are placed at its own offsets, and its start
    /// queues the chunk after it.
    func testTheQueuedChunkGoesOnWhenTheOneBeforeEnds() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let secondChunk = chunk(at: chunk(at: 0, size: SpeechService.directModeFirstChunkSize).end, size: SpeechService.directModeChunkSize)

        report(finish: first, to: speech)
        XCTAssertEqual(recorder.utterances.count, 2, "nothing new is handed over")
        XCTAssertEqual(finishes, 0)

        report(word: NSRange(location: 4, length: 5), of: second, to: speech)
        XCTAssertEqual(speech.currentWordRange, NSRange(location: secondChunk.start + 4, length: 5))

        report(start: second, to: speech)
        XCTAssertEqual(recorder.utterances.count, 3)
        XCTAssertEqual(
            try handedOver(2, by: recorder).speechString,
            chunk(at: secondChunk.end, size: SpeechService.directModeChunkSize).words(of: Self.longText)
        )
    }

    /// The queued chunk may report its start before the chunk before it
    /// reports its end. It speaks on from its start, and the late end, for a
    /// chunk no longer speaking, ends nothing.
    func testAQueuedChunkThatStartsBeforeTheEndBeforeItGoesOn() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let secondStart = chunk(at: 0, size: SpeechService.directModeFirstChunkSize).end

        report(start: second, to: speech)
        report(finish: first, to: speech)
        report(word: NSRange(location: 0, length: 3), of: second, to: speech)

        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(recorder.utterances.count, 3, "the third chunk is queued once the second starts")
        XCTAssertEqual(speech.currentWordRange, NSRange(location: secondStart, length: 3))
        XCTAssertTrue(speech.isSpeaking)
    }

    /// Spoken to its end, a text is handed over whole, in order, and its end
    /// is reported once, after the last chunk.
    func testATextIsSpokenInOrderToItsEnd() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        let start = Self.longText.utf16.count - 12_000
        speech.speak(Self.longText, fromCharOffset: start)

        var spoken = 0
        while spoken < recorder.utterances.count, spoken < 20 {
            let utterance = try handedOver(spoken, by: recorder)
            report(start: utterance, to: speech)
            report(finish: utterance, to: speech)
            spoken += 1
        }

        XCTAssertEqual(finishes, 1)
        XCTAssertGreaterThan(spoken, 2, "the rest of the text took several chunks")
        let rest = Self.longText[Self.longText.index(atUTF16Offset: start)...]
        XCTAssertTrue(haveIdenticalBytes(recorder.utterances.map(\.speechString).joined(), String(rest)))
        XCTAssertFalse(speech.isSpeaking)
    }

    /// A seek drops the queued chunk with the one speaking and starts a
    /// short chunk at the new place; callbacks for the dropped chunks then
    /// change nothing.
    func testASeekDropsTheQueuedChunk() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let dropped = try handedOver(1, by: recorder)

        speech.seek(toCharOffset: 50_000)
        let afterSeek = try handedOver(2, by: recorder)
        report(start: dropped, to: speech)
        report(finish: first, to: speech)
        report(finish: dropped, to: speech)

        XCTAssertEqual(afterSeek.speechString, chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText))
        XCTAssertEqual(recorder.utterances.count, 3, "nothing is queued for a dropped chunk")
        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(speech.currentWordRange, NSRange(location: 50_000, length: 0))
    }

    // MARK: - Utterances Speech Let Go Of (B53)

    // A stop that reaches the synthesizer before it has started the
    // utterance it is about to speak can be lost: the synthesizer starts it
    // all the same. A start of an utterance speech let go of stops at once
    // a synthesizer that holds nothing speech wants. Where live speech
    // waits behind it, the utterance is checked at the next tick: one the
    // stop reached has ended by then, or been passed by the live speech's
    // start; one not ended is stopped, and what speech handed since, which
    // that stop takes from the queue, is handed over again. After a stop the
    // synthesizer refused (`_directStopRefusedForTesting`), the start is of
    // an utterance being spoken, and is stopped at once there too. A pause
    // is lost the same way, and one sent again at the start did not hold:
    // a start heard while speech shows itself paused stops the synthesizer,
    // its place kept for Play; a continue heard before the start changes
    // nothing (one after it is Play's own: `CompletionGenerationTests`).
    // Real speech is measured on GitHub's runners
    // (`SpeechStopSameTurnProbeTests`).

    /// Speech stopped before its first utterance started, which the
    /// synthesizer starts all the same: the start stops the synthesizer at
    /// once, and nothing is handed over again for speech that was stopped.
    /// Before, the start was ignored, and a hosted test read its text aloud
    /// (B53).
    func testAStartAfterTheStopStopsTheSynthesizer() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        speech.stop()

        report(start: first, to: speech)

        let lines = speech.recentTransitionLines.lines.map(\.message)
        let stopped = lines.filter {
            $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 len=\(first.speechString.utf16.count): its start heard ")
        }
        XCTAssertEqual(stopped.count, 1, "\(lines)")
        XCTAssertTrue(
            stopped.first?.hasSuffix(" ms after speech let go of it; synthesizer stopped, speech holding nothing on it") == true,
            "\(lines)"
        )
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_START_IGNORED") }, "\(lines)")
        XCTAssertEqual(recorder.utterances.count, 1, "stopped speech was handed over again")
        XCTAssertEqual(timers.running.count, 0, "stopped speech is still watched, or its start checked later")
        XCTAssertFalse(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertNil(speech.currentWordRange)
    }

    /// Speech started again in the turn it began, as a book or chapter
    /// switch does (`speak` stops what it spoke first). Should the
    /// synthesizer start the first text all the same, the start is checked
    /// at the next tick, and the first text, not ended by then, is stopped;
    /// that stop takes the second text's chunk from the queue too, so that
    /// chunk is handed over again, and it is the one that speaks.
    func testAStaleStartAheadOfNewSpeechIsStoppedAtTheNextTick() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        speech.speak(Self.longText, fromCharOffset: 50_000)
        let first = try handedOver(0, by: recorder)
        let second = try handedOver(1, by: recorder)
        let start = chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).start
        let check = try reportStaleStart(first, to: speech, timers: timers)
        XCTAssertEqual(recorder.utterances.count, 2, "the second text was handed over again before the tick")

        timers.tick(check, times: 1)

        XCTAssertEqual(recorder.utterances.count, 3, "the second text was not handed over again")
        let again = try handedOver(2, by: recorder)
        XCTAssertEqual(again.speechString, second.speechString, "the second text was not handed over again from its start")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains {
                $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 len=\(first.speechString.utf16.count): started and not ended ")
                    && $0.hasSuffix(" ms after speech let go of it; synthesizer stopped, speaking again from offset=\(start)")
            },
            "\(lines)"
        )
        XCTAssertTrue(check.isCancelled, "the check goes on after its tick")
        XCTAssertTrue(speech.isSpeaking)

        // The chunk handed over again is the live one: its start counts.
        report(start: again, to: speech)
        let accepted = speech.recentTransitionLines.lines.map(\.message).filter { $0.hasPrefix("DIRECT_START_ACCEPTED") }
        XCTAssertEqual(accepted.count, 1, "\(accepted)")
        XCTAssertTrue(accepted.first?.hasPrefix("DIRECT_START_ACCEPTED: offset=\(start) ") == true, "\(accepted)")
        XCTAssertEqual(recorder.utterances.count, 4, "the chunk after the second text's was not queued")
    }

    /// Where live speech waits behind an utterance speech let go of, a
    /// start of that utterance is no lost stop when, before the next tick,
    /// the utterance is cancelled by the stop that reached it, or spoken to
    /// its end, or the live speech starts after it: the tick stops nothing,
    /// and nothing is handed over again.
    func testAStaleStartThatEndsBeforeTheTickStopsNothing() throws {
        /// How the utterance speech let go of ends before the tick.
        enum Ending: CaseIterable {
            case cancelled, finished, passedByTheLiveStart
        }
        for ending in Ending.allCases {
            let timers = ManualWatchdogTimers()
            let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
            defer { speech.stop() }
            speech.speak(Self.longText)
            speech.speak(Self.longText, fromCharOffset: 50_000)
            let first = try handedOver(0, by: recorder)
            let second = try handedOver(1, by: recorder)
            let check = try reportStaleStart(first, to: speech, timers: timers)

            switch ending {
            case .cancelled: report(cancel: first, to: speech)
            case .finished: report(finish: first, to: speech)
            case .passedByTheLiveStart: report(start: second, to: speech)
            }
            timers.tick(check, times: 1)

            let lines = speech.recentTransitionLines.lines.map(\.message)
            XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_STALE_STOPPED") }, "\(ending): \(lines)")
            // A live start queues the chunk after its own; nothing else is handed over.
            XCTAssertEqual(recorder.utterances.count, ending == .passedByTheLiveStart ? 3 : 2, "\(ending)")
            XCTAssertFalse(
                recorder.utterances.dropFirst(2).contains { $0.speechString == second.speechString },
                "\(ending): the live speech was handed over again"
            )
            XCTAssertTrue(check.isCancelled, "\(ending): the check goes on")
            XCTAssertTrue(speech.isSpeaking, "\(ending)")
        }
    }

    /// A stale utterance the listener pauses as it speaks ahead of the live
    /// speech: the pause holds it, so the tick finds it not ended and stops
    /// the synthesizer; that stop takes the paused speech's chunk from the
    /// queue, unheard, so Play speaks that chunk again from its start, and
    /// nothing is spoken before Play.
    func testAStaleUtterancePausedBeforeTheTickLeavesPlayToSpeakTheChunkAgain() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        speech.speak(Self.longText, fromCharOffset: 50_000)
        let first = try handedOver(0, by: recorder)
        let second = try handedOver(1, by: recorder)
        let start = chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).start
        let check = try reportStaleStart(first, to: speech, timers: timers)

        speech.pause()
        timers.tick(check, times: 1)

        XCTAssertEqual(recorder.utterances.count, 2, "paused speech was handed over before Play")
        XCTAssertTrue(speech.isPaused)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains {
                $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 ")
                    && $0.hasSuffix("; synthesizer stopped, Play speaking from offset=\(start)")
            },
            "\(lines)"
        )

        XCTAssertTrue(speech.resume(), "Play did not speak")
        XCTAssertEqual(recorder.utterances.count, 3)
        XCTAssertEqual(try handedOver(2, by: recorder).speechString, second.speechString)
    }

    /// A sleep fade begun as the synthesizer started the chunk queued
    /// before the fade, whose stop it lost: the stop that ends that chunk at
    /// the tick takes the fade's segments from the queue, so the fade is
    /// planned again from its first segment, each as quiet as before.
    func testAStaleStartAheadOfASleepFadeHandsTheFadeOverAgain() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let queued = try handedOver(1, by: recorder)
        report(word: NSRange(location: 300, length: 5), of: first, to: speech)
        speech.setSleepTimerFadeVolume(0.8, duration: 10)
        let segments = Array(recorder.utterances.dropFirst(2))
        XCTAssertFalse(segments.isEmpty, "the fade handed over no segment")
        let check = try reportStaleStart(queued, to: speech, timers: timers)

        timers.tick(check, times: 1)

        let again = Array(recorder.utterances.dropFirst(2 + segments.count))
        XCTAssertEqual(again.map(\.speechString), segments.map(\.speechString), "the fade was not planned again as it was")
        XCTAssertEqual(again.map(\.volume), segments.map(\.volume))
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains {
                $0.hasPrefix("DIRECT_STALE_STOPPED: offset=")
                    && $0.contains("; synthesizer stopped, the sleep fade planned again from offset=")
            },
            "\(lines)"
        )
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
    }

    /// The start watchdog's recovery speaks the utterance that never
    /// started again on a fresh synthesizer. Should the old synthesizer
    /// start it after all, that synthesizer is stopped at once, and the
    /// utterance spoken again on the fresh one is left speaking: before,
    /// the old synthesizer's callbacks reached nothing, and it spoke over
    /// the fresh one.
    func testAStaleStartOnAReplacedSynthesizerStopsThatSynthesizerOnly() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let stalled = try handedOver(0, by: recorder)
        let startWatchdog = try XCTUnwrap(timers.running.first, "nothing watches the utterance handed over")
        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks)
        let retry = try handedOver(1, by: recorder)
        XCTAssertFalse(try synthesizer(1, by: recorder) === synthesizer(0, by: recorder), "the synthesizer was not replaced")
        let timersBefore = timers.started.count

        report(start: stalled, to: speech)

        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains {
                $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 len=\(stalled.speechString.utf16.count): its start heard ")
                    && $0.hasSuffix(", on a replaced synthesizer; that synthesizer stopped")
            },
            "\(lines)"
        )
        XCTAssertEqual(timers.started.count, timersBefore, "the start was checked later rather than stopped")
        XCTAssertEqual(recorder.utterances.count, 2, "the utterance on the fresh synthesizer was handed over again")
        report(start: retry, to: speech)
        XCTAssertTrue(
            speech.recentTransitionLines.lines.contains { $0.message.hasPrefix("DIRECT_START_ACCEPTED: offset=0 ") },
            "the utterance spoken again on the fresh synthesizer no longer counts"
        )
    }

    /// A start of an utterance speech holds forgets every one it let go of
    /// before on that synthesizer, which can start no more: a start of one
    /// of those reported later is then no stale start, stops nothing, and
    /// is not checked.
    func testAStartOfLiveSpeechForgetsWhatWasLetGoOfBefore() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        speech.speak(Self.longText, fromCharOffset: 50_000)
        let first = try handedOver(0, by: recorder)
        report(start: try handedOver(1, by: recorder), to: speech)
        let timersBefore = timers.started.count

        report(start: first, to: speech)

        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_STALE_STOPPED") }, "\(lines)")
        XCTAssertEqual(timers.started.count, timersBefore, "a start of an utterance speech forgot is checked")
        XCTAssertEqual(recorder.utterances.count, 3, "only the chunk after the live one was to be queued")
        XCTAssertTrue(speech.isSpeaking)
    }

    /// Speech started again in the turn it began, the synthesizer refusing
    /// the stop between, as it refuses one sent before it has started what
    /// it was handed: a start of the first text after that stop is of a
    /// text being spoken, so the synthesizer is stopped at once and the
    /// second text handed over again, with no tick to wait for. Before,
    /// the first text's first word could be heard while the check waited
    /// half a second.
    func testAStaleStartAfterARefusedStopIsStoppedAtOnce() throws {
        // No timer ticks here: a start left to a check would stop nothing.
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech._directStopRefusedForTesting = true
        speech.speak(Self.longText)
        speech.speak(Self.longText, fromCharOffset: 50_000)
        let first = try handedOver(0, by: recorder)
        let second = try handedOver(1, by: recorder)
        let start = chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).start
        // Speaking the first text now, the synthesizer takes a stop.
        speech._directStopRefusedForTesting = false

        report(start: first, to: speech)

        let lines = speech.recentTransitionLines.lines.map(\.message)
        let stopped = lines.filter {
            $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 len=\(first.speechString.utf16.count): its start heard ")
        }
        XCTAssertEqual(stopped.count, 1, "\(lines)")
        XCTAssertTrue(
            stopped.first?.hasSuffix(
                " ms after speech let go of it with a stop the synthesizer refused; synthesizer stopped, "
                    + "speaking again from offset=\(start)"
            ) == true,
            "\(lines)"
        )
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_START_IGNORED") }, "\(lines)")
        XCTAssertEqual(recorder.utterances.count, 3, "the second text was not handed over again")
        let again = try handedOver(2, by: recorder)
        XCTAssertEqual(again.speechString, second.speechString, "the second text was not handed over again from its start")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
    }

    /// The synthesizer refuses both the initial stop and the one at
    /// the late start. The new passage must not wait behind the old one
    /// or play twice when the next word finally takes the stop.
    func testRefusedStopAtALateStartMovesLiveSpeechToAFreshSynthesizer() throws {
        let (speech, recorder) = makeDirectSpeech(lookup: VoiceLookup { _ in nil })
        defer { speech.stop() }
        speech.speak(Self.longText)
        let old = try synthesizer(0, by: recorder)
        let stale = try handedOver(0, by: recorder)
        speech._directStopRefusedForTesting = true
        speech.speak(Self.longText, fromCharOffset: 50_000)
        let requested = try handedOver(1, by: recorder)
        XCTAssertNotEqual(requested.speechString, stale.speechString)

        report(start: stale, to: speech)

        let fresh = try synthesizer(2, by: recorder)
        XCTAssertFalse(fresh === old, "The next passage was queued behind the refused stop")
        XCTAssertTrue(speech._reportsToSpeechForTesting(fresh))
        XCTAssertFalse(speech._reportsToSpeechForTesting(old))
        XCTAssertNotNil(old.delegate, "A word of the stopped passage must still be stopped")
        XCTAssertEqual(recorder.utterances.count, 3)
        XCTAssertEqual(recorder.utterances.last?.speechString, requested.speechString)
        XCTAssertTrue(speech.isSpeaking)
    }

    /// A start of stopped speech's utterance, whose stop the synthesizer
    /// refuses all the same: the line says the synthesizer stopped nothing,
    /// so a train's log shows the speech B53 left going on. Before, the
    /// line said the synthesizer stopped, whatever the stop returned.
    func testAStaleStopTheSynthesizerRefusesSaysItStoppedNothing() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        let old = speech._directSynthesizerForTesting
        speech.stop()
        speech._directStopRefusedForTesting = true

        report(start: first, to: speech)

        XCTAssertFalse(speech._directSynthesizerForTesting === old, "Play would wait behind a refused stop")
        XCTAssertNotNil(old.delegate, "Nobody would stop the old voice at its next word")
        XCTAssertFalse(speech.isSpeaking)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        let stopped = lines.filter { $0.hasPrefix("DIRECT_STALE_STOPPED: offset=0 ") }
        XCTAssertEqual(stopped.count, 1, "\(lines)")
        XCTAssertTrue(
            stopped.first?.hasSuffix("; synthesizer said it stopped nothing, speech holding nothing on it") == true,
            "\(lines)"
        )
    }

    /// Speech paused in the turn it began, before the synthesizer started
    /// its first utterance: the synthesizer loses the pause and starts the
    /// utterance all the same, its voice warm reporting a continue first
    /// (train 1207-0325). The continue changes nothing; the start stops the
    /// synthesizer, hands it nothing more, and keeps the utterance's start
    /// for Play, which speaks it from there, while speech still shows
    /// itself paused. A pause sent again at the start, as before, did not
    /// hold on GitHub's runner, and the text was heard (B53, train
    /// 1207-0721). A continue heard after the start is Play's own
    /// (`CompletionGenerationTests`).
    func testAStartWhileSpeechShowsItselfPausedStopsTheSynthesizerForPlay() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        speech.pause()
        let first = try handedOver(0, by: recorder)

        report(continue: first, to: speech)
        XCTAssertTrue(speech.isPaused, "the continue before the start showed paused speech playing")
        report(start: first, to: speech)

        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertEqual(
            lines.filter {
                $0 == "DIRECT_PAUSED_START_STOPPED: the synthesizer started while speech showed itself paused; "
                    + "synthesizer stopped, Play speaking from offset=0"
            }.count,
            1,
            "\(lines)"
        )
        XCTAssertEqual(recorder.utterances.count, 1, "the synthesizer was handed more while speech showed itself paused")
        XCTAssertTrue(speech.isPaused, "the start showed paused speech playing")
        XCTAssertTrue(speech.isSpeaking)

        XCTAssertTrue(speech.resume(), "Play did not go on")
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(recorder.utterances.count, 2, "Play handed the synthesizer nothing")
        let again = try handedOver(1, by: recorder)
        XCTAssertEqual(again.speechString, first.speechString, "Play did not speak the stopped utterance from its start")
    }

    /// A refused stop while paused must neither resume the book nor
    /// let the next Play wait behind the old speech.
    func testARefusedStopAtAPausedStartKeepsThePassageForPlay() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText, fromCharOffset: 50_000)
        speech.pause()
        let first = try handedOver(0, by: recorder)
        let old = try synthesizer(0, by: recorder)
        speech._directStopRefusedForTesting = true
        report(start: first, to: speech)
        XCTAssertTrue(speech.isPaused)
        XCTAssertEqual(recorder.utterances.count, 1)
        XCTAssertTrue(speech.resume())
        XCTAssertFalse(try synthesizer(1, by: recorder) === old)
        XCTAssertEqual(try handedOver(1, by: recorder).speechString, first.speechString)
    }

    // MARK: - Markup

    /// A text with tag-shaped markup, which the Mac's speech engine reads
    /// as markup, is handed over guarded (`SpeechMarkupGuard`): each chunk
    /// at exactly the chunk's length, its brackets angle quotation marks
    /// and every other unit the text's own. The words the synthesizer
    /// reports for a guarded chunk land where they land in the same text
    /// with the markup blanked out, so the guard moves no offset.
    func testMarkupIsHandedOverGuardedWithoutMovingAnyWord() throws {
        var prose = BenchmarkProse(seed: 0x5A_FE)
        let lead = prose.text(utf16Length: 1_200)
        let sentence = SpeechMarkupGuardTests.rainbowsEndSentence
        // The same text with the markup's brackets as spaces: the same
        // length, no markup.
        let blanked = sentence.replacingOccurrences(of: "<", with: " ").replacingOccurrences(of: ">", with: " ")
        let marked = lead + " " + sentence + " " + Self.longText
        let plain = lead + " " + blanked + " " + Self.longText
        XCTAssertEqual(marked.utf16.count, plain.utf16.count)
        let firstChunk = DirectSpeechChunk.starting(at: 0, in: marked, maximumLength: SpeechService.directModeFirstChunkSize)
        let secondChunk = DirectSpeechChunk.starting(at: firstChunk.end, in: marked, maximumLength: SpeechService.directModeChunkSize)
        XCTAssertLessThan(firstChunk.end, lead.utf16.count, "the sentence lies in the second chunk")

        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        let (twin, twinRecorder) = makeDirectSpeech()
        defer { twin.stop() }
        var words: [String] = []
        speech.onWordSpoken = { _, word in words.append(word) }
        speech.speak(marked)
        twin.speak(plain)
        let first = try handedOver(0, by: recorder)
        let twinFirst = try handedOver(0, by: twinRecorder)
        report(start: first, to: speech)
        report(start: twinFirst, to: twin)

        // The first chunk, without markup, is handed over as it is; the
        // second, with the sentence, guarded and at its own length.
        XCTAssertEqual(first.speechString, firstChunk.words(of: marked))
        let second = try handedOver(1, by: recorder)
        let secondWords = secondChunk.words(of: marked)
        XCTAssertEqual(second.speechString, SpeechMarkupGuard.neutralized(secondWords))
        XCTAssertNotEqual(second.speechString, secondWords, "the chunk held markup")
        XCTAssertFalse(second.speechString.contains("<"))
        XCTAssertEqual(second.speechString.utf16.count, secondChunk.end - secondChunk.start)
        let twinSecond = try handedOver(1, by: twinRecorder)
        XCTAssertEqual(twinSecond.speechString, secondChunk.words(of: plain))
        XCTAssertEqual(twinSecond.speechString.utf16.count, second.speechString.utf16.count)

        // Once the first chunk ends, the second is the one speaking, and a
        // word before the markup, one between the tags, and one after the
        // closing tag land at the same place for both texts.
        report(finish: first, to: speech)
        report(finish: twinFirst, to: twin)
        for word in ["Braun", "recruit", "reply"] {
            let local = (secondWords as NSString).range(of: word)
            XCTAssertNotEqual(local.location, NSNotFound, word)
            report(word: local, of: second, to: speech)
            report(word: local, of: twinSecond, to: twin)
            let expected = NSRange(location: secondChunk.start + local.location, length: local.length)
            XCTAssertEqual(speech.currentWordRange, expected, word)
            XCTAssertEqual(twin.currentWordRange, expected, word)
            XCTAssertEqual((marked as NSString).substring(with: expected), word)
        }
        XCTAssertEqual(words, ["Braun", "recruit", "reply"])
    }

    // MARK: - Words Reported Past the Text

    /// Which ranges the synthesizer reports are read as words
    /// (`SpeechService.isUsableSpokenRange(_:inTextOfLength:)`): those lying
    /// within the utterance's text, an empty one at its very end included,
    /// and none that runs past the end, starts past it, starts at
    /// `NSNotFound`, or is negative. Decided on its own, so this cannot trap
    /// whatever the decision: reading the word of a range past the end
    /// raised an exception that ended TextMouth.
    func testOnlyARangeWithinTheUtterancesTextIsReadAsAWord() {
        let length = 20
        let usable = [
            NSRange(location: 0, length: 4),
            NSRange(location: 16, length: 4),
            NSRange(location: 0, length: 20),
            NSRange(location: 20, length: 0),
        ]
        let unusable = [
            NSRange(location: 17, length: 4),
            NSRange(location: 21, length: 0),
            NSRange(location: 0, length: 21),
            NSRange(location: NSNotFound, length: 0),
            NSRange(location: NSNotFound, length: 4),
            NSRange(location: 4, length: Int.max),
            NSRange(location: -1, length: 4),
            NSRange(location: 4, length: -1),
        ]
        for range in usable {
            XCTAssertTrue(SpeechService.isUsableSpokenRange(range, inTextOfLength: length), "\(range) was not read")
        }
        for range in unusable {
            XCTAssertFalse(SpeechService.isUsableSpokenRange(range, inTextOfLength: length), "\(range) was read")
        }
    }

    /// A word the synthesizer reports past the end of the live utterance's
    /// text, as it may by its own accounting, moves nothing: the cursor
    /// stays at the word reported before, one trace line names the range
    /// and the text's length, and nothing traps, where reading the word
    /// once ended TextMouth. A word within the text still moves the cursor.
    func testAWordReportedPastTheEndOfItsUtteranceLeavesTheCursorWhereItWas() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var cursor: [NSRange] = []
        speech.onWordSpoken = { range, _ in cursor.append(range) }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: 0, length: 4), of: first, to: speech)
        let length = first.speechString.utf16.count

        report(word: NSRange(location: length - 2, length: 10), of: first, to: speech)
        report(word: NSRange(location: NSNotFound, length: 0), of: first, to: speech)

        XCTAssertEqual(cursor, [NSRange(location: start, length: 4)], "a word past the end moved the cursor")
        XCTAssertEqual(speech.currentWordRange, NSRange(location: start, length: 4))
        XCTAssertTrue(speech.isSpeaking, "a word past the end stopped speech")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains("SPOKEN_RANGE_IGNORED: location=\(length - 2) length=10 utteranceLength=\(length)"),
            "\(lines)"
        )
        XCTAssertTrue(
            lines.contains("SPOKEN_RANGE_IGNORED: location=\(NSNotFound) length=0 utteranceLength=\(length)"),
            "\(lines)"
        )

        report(word: NSRange(location: 5, length: 3), of: first, to: speech)
        XCTAssertEqual(cursor.last, NSRange(location: start + 5, length: 3), "a word within the text did not move the cursor")
    }

    // MARK: - Recovery after the system cancels the live utterance

    /// When the system cancels the live utterance on its own, as the speech
    /// engine does with a text it refuses, speech replaces its synthesizer
    /// with a fresh one, its delegate attached, and speaks the cancelled
    /// chunk again from the chunk's start; the chapter does not end.
    func testACancelledLiveUtteranceIsSpokenAgainOnAFreshSynthesizer() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let secondChunk = chunk(at: chunk(at: 0, size: SpeechService.directModeFirstChunkSize).end, size: SpeechService.directModeChunkSize)
        // The first chunk ends: the queued second is live, and never starts.
        report(finish: first, to: speech)
        let before = speech._directSynthesizerForTesting

        let lines = logLines(in: .speechTransitions) {
            report(cancel: second, to: speech)
        }

        let after = speech._directSynthesizerForTesting
        XCTAssertFalse(before === after, "the synthesizer was not replaced")
        XCTAssertTrue(speech._reportsToSpeechForTesting(after), "the fresh synthesizer reports to speech")
        XCTAssertEqual(recorder.utterances.count, 3, "the chunk is handed over again")
        XCTAssertEqual(
            try handedOver(2, by: recorder).speechString,
            chunk(at: secondChunk.start, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(finishes, 0)
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_CANCEL_UNEXPECTED:") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_SYNTH_REPLACED:") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY offset=\(secondChunk.start) ") }, "\(lines)")
    }

    /// A chunk cancelled after some of its words were heard is spoken again
    /// from its last reported word, so nothing heard is heard twice.
    func testAChunkCancelledMidWayIsSpokenAgainFromItsLastWord() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: 300, length: 5), of: first, to: speech)
        XCTAssertEqual(recorder.utterances.count, 2, "the next chunk was queued at the start")

        let lines = logLines(in: .speechTransitions) {
            report(cancel: first, to: speech)
        }

        XCTAssertEqual(recorder.utterances.count, 3)
        XCTAssertEqual(
            try handedOver(2, by: recorder).speechString,
            chunk(at: 300, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY offset=300 ") }, "\(lines)")
        XCTAssertTrue(speech.isSpeaking)
    }

    /// Cancelled again at the same place, on the fresh synthesizer, speech
    /// ends there: it shows itself stopped at the cursor, not paused, keeps
    /// its text for Play, the chapter neither ends nor moves on, and the
    /// reader is told, which tells the listener itself (B05), so that speech
    /// says nothing over it. Speech with no reader to tell says why itself,
    /// in the pinned words.
    func testACancelOfTheRetryEndsSpeechAndTellsTheReaderOrTheListener() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        var refusals: [SpeechRefusal] = []
        var cursor: [NSRange] = []
        speech.onUtteranceFinished = { finishes += 1 }
        speech.onSpeechRefused = { refusals.append($0) }
        speech.onWordSpoken = { range, _ in cursor.append(range) }
        // The refused chunk never starts, so nothing is queued after it.
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)
        XCTAssertTrue(speech.isSpeaking, "the first cancel is retried")

        var lines: [String] = []
        let announced = recordingAnnouncements {
            lines = logLines(in: .speechTransitions) {
                report(cancel: retry, to: speech)
            }
        }

        XCTAssertFalse(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertFalse(speech.isActive)
        XCTAssertEqual(speech.currentWordRange, NSRange(location: start, length: 0))
        XCTAssertEqual(cursor.last, NSRange(location: start, length: 0))
        XCTAssertEqual(speech.currentText, Self.longText, "the text is kept for Play")
        XCTAssertEqual(finishes, 0, "the chapter did not end")
        XCTAssertEqual(refusals.count, 1)
        XCTAssertEqual(refusals.first?.offset, start)
        XCTAssertEqual(recorder.utterances.count, 2, "nothing more is handed over")
        XCTAssertEqual(announced.announcements, [], "speech spoke over the reader it told")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY_FAILED: offset=\(start) ") }, "\(lines)")

        // With no reader to tell, speech tells the listener itself.
        speech.onSpeechRefused = nil
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(2, by: recorder), to: speech)
        let alone = try recordingAnnouncements {
            report(cancel: try handedOver(3, by: recorder), to: speech)
        }
        XCTAssertFalse(speech.isActive)
        XCTAssertEqual(alone.announcements.map(\.message), [SpeechService.engineRefusedAnnouncement])
        XCTAssertEqual(SpeechService.engineRefusedAnnouncement, "Speech stopped: the Mac's speech engine refused this text.")
    }

    /// Speech that ends on a refusal tells its reader what was refused, for
    /// the report of the refusal (B05): where speech stopped; the retry the
    /// engine refused, exactly as it was handed over, strictly guarded, with
    /// its voice, rate, pitch, and volume; the speed; and the speech log's
    /// newest lines, which end with the stop and hold no words of the book.
    func testARefusalTellsTheReaderWhatWasRefused() throws {
        let text = Self.distinctText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var refusals: [SpeechRefusal] = []
        speech.onSpeechRefused = { refusals.append($0) }
        let refusedChunk = DirectSpeechChunk.starting(at: 20_000, in: text, maximumLength: SpeechService.directModeFirstChunkSize)
        speech.speak(text, fromCharOffset: refusedChunk.start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)

        recordingAnnouncements {
            report(cancel: retry, to: speech)
        }

        XCTAssertEqual(refusals.count, 1)
        let refusal = try XCTUnwrap(refusals.first)
        XCTAssertEqual(refusal.offset, refusedChunk.start)
        XCTAssertEqual(refusal.refusedRange, refusedChunk.start..<refusedChunk.end, "the retry spoke the refused chunk again")
        XCTAssertEqual(refusal.refusedText, retry.speechString, "not the text as it was handed over")
        XCTAssertEqual(refusal.refusedText, SpeechMarkupGuard.neutralizedStrictly(refusedChunk.words(of: text)))
        XCTAssertEqual(refusal.strictlyGuardedRange, refusedChunk.start..<refusedChunk.end)
        XCTAssertEqual(refusal.voice, retry.voice.map { SpeechRefusal.Voice($0) })
        XCTAssertEqual(refusal.voice?.identifier, speech.currentVoice?.identifier)
        XCTAssertEqual(refusal.wordsPerMinute, speech.wordsPerMinute)
        XCTAssertEqual(refusal.rate, retry.rate)
        XCTAssertEqual(refusal.pitchMultiplier, retry.pitchMultiplier)
        XCTAssertEqual(refusal.volume, retry.volume)

        let messages = refusal.recentLines.map(\.message)
        XCTAssertLessThanOrEqual(messages.count, RecentTransitionLines.defaultCapacity)
        XCTAssertEqual(
            messages.last,
            "DIRECT_RETRY_FAILED: offset=\(refusedChunk.start) chunkStart=\(refusedChunk.start) "
                + "chunkEnd=\(refusedChunk.end); speech stopped, the listener told"
        )
        for tag in ["DIRECT_CANCEL_UNEXPECTED:", "DIRECT_SYNTH_REPLACED:", "DIRECT_RETRY offset=\(refusedChunk.start) "] {
            XCTAssertTrue(messages.contains { $0.hasPrefix(tag) }, "\(tag) is missing: \(messages)")
        }
        for word in Self.distinctWords {
            XCTAssertFalse(messages.contains { $0.contains(word) }, "\(word) reached the lines: \(messages)")
        }
    }

    /// A refusal heard while paused, at a place whose one retry was taken
    /// already, ends speech there at once, the pause notwithstanding, and
    /// the reader is told of the retry the engine refused.
    func testARefusalWhilePausedAfterTheRetryEndsSpeechThere() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var refusals: [SpeechRefusal] = []
        speech.onSpeechRefused = { refusals.append($0) }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)
        speech.pause()

        let lines = logLines(in: .speechTransitions) {
            _ = recordingAnnouncements {
                report(cancel: retry, to: speech)
            }
        }

        XCTAssertFalse(speech.isActive, "a refusal of the retry while paused did not end speech")
        XCTAssertEqual(recorder.utterances.count, 2, "something was handed over again")
        XCTAssertEqual(refusals.count, 1)
        XCTAssertEqual(refusals.first?.offset, start)
        XCTAssertEqual(refusals.first?.refusedText, retry.speechString)
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_CANCEL_UNEXPECTED: live utterance cancelled while app was paused") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY_FAILED: offset=\(start) ") }, "\(lines)")
    }

    /// The retry speaks the refused chunk strictly guarded, every bracket
    /// silent, so that a shape the default guard misses is not refused
    /// twice; the chunk after it goes back to the default guard, which
    /// leaves a lone "less than" to be spoken. Every length, and so every
    /// word's place, stays.
    func testTheRetrySpeaksTheRefusedChunkStrictlyAndOnlyThatChunk() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let text = Self.bracketedText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(text)
        let refusedChunk = DirectSpeechChunk.starting(at: 0, in: text, maximumLength: SpeechService.directModeFirstChunkSize)
        let refused = try handedOver(0, by: recorder)
        XCTAssertEqual(refused.speechString, refusedChunk.words(of: text), "the default guard leaves lone brackets")
        XCTAssertTrue(refused.speechString.contains("<"))

        let lines = logLines(in: .speechTransitions) {
            report(cancel: refused, to: speech)
        }

        let retry = try handedOver(1, by: recorder)
        XCTAssertEqual(retry.speechString, SpeechMarkupGuard.neutralizedStrictly(refusedChunk.words(of: text)))
        XCTAssertFalse(retry.speechString.contains("<"))
        XCTAssertFalse(retry.speechString.contains(">"))
        XCTAssertEqual(retry.speechString.utf16.count, refusedChunk.end - refusedChunk.start)
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY offset=0 ") }, "\(lines)")

        // The retry starts, which queues the chunk after it: that chunk is
        // guarded as usual, its lone brackets kept.
        report(start: retry, to: speech)
        let next = try handedOver(2, by: recorder)
        let nextChunk = DirectSpeechChunk.starting(at: refusedChunk.end, in: text, maximumLength: SpeechService.directModeChunkSize)
        XCTAssertEqual(next.speechString, nextChunk.words(of: text))
        XCTAssertTrue(next.speechString.contains("<"), "a later chunk lost its lone brackets")

        // A word of the retry lands at its own place in the text.
        let tide = (retry.speechString as NSString).range(of: "tide")
        report(word: tide, of: retry, to: speech)
        XCTAssertEqual(speech.currentWordRange, tide)
        XCTAssertEqual((text as NSString).substring(with: tide), "tide")
    }

    /// When a long chunk is refused, the whole rest of it is strictly
    /// guarded, though the retry speaks it in a short chunk and the one
    /// queued after it: that one is strict up to the refused chunk's end
    /// and guarded as usual after it. A new speech guards as usual again.
    func testTheRestOfALongRefusedChunkIsStrictAcrossTheRetrysChunks() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let text = Self.bracketedText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(text)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let firstChunk = DirectSpeechChunk.starting(at: 0, in: text, maximumLength: SpeechService.directModeFirstChunkSize)
        let secondChunk = DirectSpeechChunk.starting(at: firstChunk.end, in: text, maximumLength: SpeechService.directModeChunkSize)
        // The first chunk ends: the queued second is live, and never starts.
        report(finish: first, to: speech)
        report(cancel: second, to: speech)

        // The retry, a short chunk from where the refused one began: strict.
        let retry = try handedOver(2, by: recorder)
        let retryChunk = DirectSpeechChunk.starting(at: secondChunk.start, in: text, maximumLength: SpeechService.directModeFirstChunkSize)
        XCTAssertEqual(retry.speechString, SpeechMarkupGuard.neutralizedStrictly(retryChunk.words(of: text)))

        // The chunk queued at its start: strict to the refused chunk's end.
        report(start: retry, to: speech)
        let next = try handedOver(3, by: recorder)
        let nextChunk = DirectSpeechChunk.starting(at: retryChunk.end, in: text, maximumLength: SpeechService.directModeChunkSize)
        let strictLength = secondChunk.end - nextChunk.start
        XCTAssertEqual(
            next.speechString,
            SpeechMarkupGuard.neutralized(nextChunk.words(of: text), strictlyWithin: 0..<strictLength)
        )
        let units = Array(next.speechString.utf16)
        guard strictLength > 0, strictLength < units.count else {
            return XCTFail("the refused chunk should end inside the chunk after the retry, at \(strictLength) of \(units.count)")
        }
        XCTAssertFalse(units[..<strictLength].contains(0x3C), "the rest of the refused chunk kept a bracket")
        XCTAssertTrue(units[strictLength...].contains(0x3C), "the text after the refused chunk lost its lone brackets")

        // A new speech guards as usual from its first chunk.
        speech.speak(text, fromCharOffset: secondChunk.start)
        let again = try handedOver(4, by: recorder)
        XCTAssertEqual(again.speechString, retryChunk.words(of: text))
    }

    /// A refusal in a chapter's last chunk is spoken again, strictly, to
    /// the chapter's end, after which nothing is queued and the chapter
    /// ends once, as it would have without the refusal.
    func testARefusalInTheLastChunkStillEndsTheChapterOnce() throws {
        let text = Self.bracketedText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        let lastChunk = DirectSpeechChunk.starting(
            at: text.utf16.count - 600, in: text, maximumLength: SpeechService.directModeFirstChunkSize
        )
        XCTAssertFalse(lastChunk.isPartial, "the chunk is not the chapter's last")
        speech.speak(text, fromCharOffset: lastChunk.start)

        report(cancel: try handedOver(0, by: recorder), to: speech)

        let retry = try handedOver(1, by: recorder)
        XCTAssertEqual(retry.speechString, SpeechMarkupGuard.neutralizedStrictly(lastChunk.words(of: text)))
        report(start: retry, to: speech)
        XCTAssertEqual(recorder.utterances.count, 2, "something was queued after the chapter's last chunk")
        XCTAssertEqual(finishes, 0)
        report(finish: retry, to: speech)
        XCTAssertEqual(finishes, 1)
        XCTAssertFalse(speech.isSpeaking)
    }

    /// A refusal heard while speech is paused, as when Pause is pressed
    /// just as the engine refuses a chunk, lets go of the refusing
    /// synthesizer at once and keeps the pause: nothing is heard until
    /// Play, which speaks the chunk again from its start on a fresh
    /// synthesizer, strictly guarded. That was the place's one retry:
    /// refused there again, speech ends with the announcement.
    func testARefusalWhilePausedIsSpokenAgainAtPlay() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let text = Self.bracketedText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(text)
        let refused = try handedOver(0, by: recorder)
        let refusing = try synthesizer(0, by: recorder)
        speech.pause()
        XCTAssertTrue(speech.isPaused)

        let lines = logLines(in: .speechTransitions) {
            report(cancel: refused, to: speech)
        }

        XCTAssertTrue(speech.isPaused, "the pause did not stand")
        XCTAssertTrue(speech.isActive)
        XCTAssertEqual(recorder.utterances.count, 1, "something was handed over while paused")
        XCTAssertFalse(speech._directSynthesizerForTesting === refusing, "the synthesizer that refused is kept")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_CANCEL_UNEXPECTED: live utterance cancelled while app was paused") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY_AT_RESUME offset=0 ") }, "\(lines)")

        XCTAssertTrue(speech.resume())
        XCTAssertFalse(speech.isPaused)
        XCTAssertTrue(speech.isSpeaking)
        let retry = try handedOver(1, by: recorder)
        let chunk = DirectSpeechChunk.starting(at: 0, in: text, maximumLength: SpeechService.directModeFirstChunkSize)
        XCTAssertEqual(retry.speechString, SpeechMarkupGuard.neutralizedStrictly(chunk.words(of: text)))
        XCTAssertFalse(try synthesizer(1, by: recorder) === refusing, "Play went to the synthesizer that refused")

        let announced = recordingAnnouncements {
            report(cancel: retry, to: speech)
        }
        XCTAssertFalse(speech.isActive, "a second refusal at the same place did not end speech")
        XCTAssertEqual(announced.announcements.map(\.message), [SpeechService.engineRefusedAnnouncement])
    }

    /// A sleep-fade segment the engine refuses lets go of the refusing
    /// synthesizer, which would leave the rest of the fade silent and the
    /// next Play too, and the fade goes on from the same place on a fresh
    /// one, no louder, the refused segment strictly guarded; refused there
    /// again, speech ends with the announcement.
    func testARefusedFadeSegmentGoesOnStrictlyOnAFreshSynthesizer() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let text = Self.bracketedText
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(text)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        // The cursor on the "3" of "3 < 4", so the fade's first segment
        // holds a lone bracket.
        let three = (text as NSString).range(of: "3 < 4").location
        report(word: NSRange(location: three, length: 1), of: first, to: speech)
        let handedBeforeTheFade = recorder.utterances.count
        // No rendered audio: the fade queues quieter utterances, planned as
        // the service plans them, over the fade's duration times its volume.
        let fadeDuration = 10 * Double(Float(0.8))
        speech.setSleepTimerFadeVolume(0.8, duration: 10)
        let planned = DirectSpeechFadePlanner.segments(
            in: text, fromUTF16Offset: three, duration: fadeDuration, wordsPerMinute: speech.wordsPerMinute, startingVolume: 0.8
        )
        let firstPlanned = try XCTUnwrap(planned.first)
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheFade + planned.count)
        let refused = try handedOver(handedBeforeTheFade, by: recorder)
        XCTAssertEqual(refused.speechString, firstPlanned.text, "the default guard leaves lone brackets")
        XCTAssertTrue(firstPlanned.text.contains("<"))
        let refusing = try synthesizer(handedBeforeTheFade, by: recorder)

        let lines = logLines(in: .speechTransitions) {
            report(cancel: refused, to: speech)
        }

        XCTAssertFalse(speech._directSynthesizerForTesting === refusing, "the synthesizer that refused is kept")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertTrue(lines.contains { $0.contains("SLEEP_FADE_DIRECT_SEGMENT_REFUSED: offset=\(three) ") }, "\(lines)")
        // The fade planned anew from the same place, no louder.
        let replanned = DirectSpeechFadePlanner.segments(
            in: text, fromUTF16Offset: three, duration: fadeDuration, wordsPerMinute: speech.wordsPerMinute, startingVolume: refused.volume
        )
        let firstReplanned = try XCTUnwrap(replanned.first)
        let goesOnIndex = handedBeforeTheFade + planned.count
        XCTAssertEqual(recorder.utterances.count, goesOnIndex + replanned.count, "the fade did not go on")
        let goesOn = try handedOver(goesOnIndex, by: recorder)
        XCTAssertEqual(
            goesOn.speechString,
            SpeechMarkupGuard.neutralized(firstReplanned.text, strictlyWithin: 0..<(firstPlanned.endUTF16Offset - three))
        )
        XCTAssertFalse(goesOn.speechString.contains("<"), "the refused segment kept a bracket")
        XCTAssertLessThanOrEqual(goesOn.volume, refused.volume, "the fade grew louder")
        XCTAssertFalse(try synthesizer(goesOnIndex, by: recorder) === refusing)

        var announced = AnnouncementRecorder()
        let ending = logLines(in: .speechTransitions) {
            announced = recordingAnnouncements {
                report(cancel: goesOn, to: speech)
            }
        }
        XCTAssertFalse(speech.isActive, "a second refusal at the same place did not end speech")
        XCTAssertEqual(announced.announcements.map(\.message), [SpeechService.engineRefusedAnnouncement])
        // What was refused is the segment, not the whole fade (B05).
        let segmentEnd = three + goesOn.speechString.utf16.count
        XCTAssertTrue(
            ending.contains { $0.contains("DIRECT_RETRY_FAILED: offset=\(three) chunkStart=\(three) chunkEnd=\(segmentEnd);") },
            "\(ending)"
        )
    }

    /// A sleep-fade segment cancelled by the app's own stop, as a pause
    /// during the fade makes, is no refusal: the synthesizer stays, and
    /// nothing more is handed over.
    func testAFadeSegmentTheAppStoppedIsNoRefusal() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        report(start: try handedOver(0, by: recorder), to: speech)
        let handedBeforeTheFade = recorder.utterances.count
        speech.setSleepTimerFadeVolume(0.8, duration: 10)
        let segment = try handedOver(handedBeforeTheFade, by: recorder)
        let before = speech._directSynthesizerForTesting
        speech.pause()
        let handed = recorder.utterances.count

        report(cancel: segment, to: speech)

        XCTAssertTrue(speech._directSynthesizerForTesting === before, "a stop of the app's replaced the synthesizer")
        XCTAssertEqual(recorder.utterances.count, handed)
        XCTAssertTrue(speech.isPaused)
    }

    /// Speech that stopped after a refusal speaks again when asked, and
    /// not on the synthesizer that refused the retry, which would never
    /// speak again (October 7): Play goes to a fresh synthesizer, which
    /// reports to speech, and may be cancelled and retried once more there.
    /// The recorder notes the synthesizer each utterance would have reached.
    func testSpeechSpeaksAgainAfterARefusalEndedIt() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText, fromCharOffset: 20_000)
        let first = try synthesizer(0, by: recorder)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        // The retry went to a fresh synthesizer, which refuses it too.
        let refusing = try synthesizer(1, by: recorder)
        XCTAssertFalse(refusing === first, "the retry went to the synthesizer that refused the chunk")
        try recordingAnnouncements {
            report(cancel: try handedOver(1, by: recorder), to: speech)
        }
        XCTAssertFalse(speech.isActive)
        XCTAssertFalse(speech._directSynthesizerForTesting === refusing, "the synthesizer that refused the retry is kept")
        XCTAssertTrue(speech._reportsToSpeechForTesting(speech._directSynthesizerForTesting))

        speech.speak(Self.longText, fromCharOffset: 20_000)
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertEqual(recorder.utterances.count, 3)
        let afterTheEnd = try synthesizer(2, by: recorder)
        XCTAssertFalse(afterTheEnd === refusing, "Play went to the synthesizer that refused, which never speaks again")
        XCTAssertFalse(afterTheEnd === first)
        XCTAssertTrue(speech._reportsToSpeechForTesting(afterTheEnd), "the synthesizer Play went to reports to speech")
        report(cancel: try handedOver(2, by: recorder), to: speech)
        XCTAssertEqual(recorder.utterances.count, 4, "a new speech may be retried once again")
        XCTAssertTrue(speech.isSpeaking)
    }

    /// The place of a retry is forgotten once speech reports a word past
    /// it. The engine refuses a chunk, the retry speaks on past the place
    /// where it began, and the listener later moves back to that place,
    /// where the engine refuses again: that is a new refusal, which gets
    /// its own retry, where the place's second refusal once ended speech at
    /// once, however long after speech had moved on.
    func testARefusalAtARetrysPlaceAfterSpeechMovedOnGetsItsOwnRetry() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var refusals = 0
        speech.onSpeechRefused = { _ in refusals += 1 }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)
        report(start: retry, to: speech)
        // The retry says its first word, at the place, and goes on past it.
        report(word: NSRange(location: 0, length: 4), of: retry, to: speech)
        report(word: NSRange(location: 40, length: 5), of: retry, to: speech)

        // The listener moves back to the place, and the engine refuses there.
        speech.seek(toCharOffset: start)
        let refusedAgain = try XCTUnwrap(recorder.utterances.last)
        report(cancel: refusedAgain, to: speech)

        XCTAssertTrue(speech.isSpeaking, "the refusal after speech moved on ended speech without its retry")
        XCTAssertEqual(refusals, 0)
        let retriedAgain = try XCTUnwrap(recorder.utterances.last)
        XCTAssertFalse(retriedAgain === refusedAgain, "the refused chunk was not spoken again")
        XCTAssertEqual(
            retriedAgain.speechString,
            SpeechMarkupGuard.neutralizedStrictly(chunk(at: start, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText))
        )
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(lines.contains("DIRECT_RETRY_PLACE_PASSED: offset=\(start + 40) place=\(start)"), "\(lines)")
        XCTAssertEqual(lines.filter { $0.hasPrefix("DIRECT_RETRY offset=\(start) ") }.count, 2, "\(lines)")
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_RETRY_FAILED") }, "\(lines)")
    }

    /// A word reported at the retry's place itself is not past it: refused
    /// there again, speech ends, as at the place's second refusal.
    func testAWordAtTheRetrysPlaceIsNotPastIt() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var refusals = 0
        speech.onSpeechRefused = { _ in refusals += 1 }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)
        report(start: retry, to: speech)
        report(word: NSRange(location: 0, length: 4), of: retry, to: speech)

        recordingAnnouncements {
            report(cancel: retry, to: speech)
        }

        XCTAssertFalse(speech.isActive, "a second refusal at the place, with no word past it, did not end speech")
        XCTAssertEqual(refusals, 1)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_RETRY_PLACE_PASSED") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("DIRECT_RETRY_FAILED: offset=\(start) ") }, "\(lines)")
    }


    // MARK: - Switching to rendered audio

    // The engine plays silence installed as audio rendered from the text,
    // at volume 0, so nothing is heard.

    /// A sleep fade that begins during direct speech fades it through
    /// quieter utterances from the last word reported, planned once at the
    /// fade's first step, and never switches it to the audio the engine
    /// holds of this speech: that switch, made while speech was heard,
    /// could repeat or skip a few words as the fade began. At every step of
    /// the fade, down to silence, speech stays direct and the engine silent.
    func testASleepFadeNeverSwitchesDirectSpeechToRenderedAudio() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: 300, length: 5), of: first, to: speech)
        let handedBeforeTheFade = recorder.utterances.count

        // The fade's steps, from full volume to silence, as the sleep timer
        // takes them over its ten seconds.
        for step in stride(from: 10, through: 0, by: -1) {
            speech.setSleepTimerFadeVolume(Float(step) / 10, duration: 10)
            XCTAssertTrue(speech.usingDirectMode, "the step to \(step) tenths switched speech to rendered audio")
            XCTAssertFalse(speech.audioEngine.isPlaying, "the step to \(step) tenths started the rendered audio")
        }

        let planned = DirectSpeechFadePlanner.segments(
            in: Self.longText, fromUTF16Offset: 300, duration: 10, wordsPerMinute: speech.wordsPerMinute
        )
        let fade = recorder.utterances.dropFirst(handedBeforeTheFade)
        XCTAssertFalse(planned.isEmpty)
        XCTAssertEqual(fade.map(\.speechString), planned.map(\.text), "the fade was not planned once, from the last word")
        XCTAssertEqual(fade.map(\.volume), planned.map(\.volume))
        XCTAssertTrue(speech.isSpeaking)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertFalse(lines.contains { $0.hasPrefix("SLEEP_FADE_SWITCH") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("SLEEP_FADE_DIRECT_STARTED: offset=300 ") }, "\(lines)")
    }

    /// Speech already playing from rendered audio, switched to at a seek,
    /// where nothing is heard, fades through the engine's mixer at every
    /// step of a sleep fade and stays with the engine: nothing is handed to
    /// the synthesizer. The audio is silence, so nothing is heard at any
    /// volume.
    func testASleepFadeOfRenderedAudioFadesTheEngine() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        report(start: try handedOver(0, by: recorder), to: speech)
        speech.seek(toCharOffset: 300)
        settle(speech.audioEngine)
        XCTAssertFalse(speech.usingDirectMode, "the seek did not switch to rendered audio")
        XCTAssertTrue(speech.audioEngine.isPlaying, "the rendered audio did not start")
        let handedBeforeTheFade = recorder.utterances.count

        for volume: Float in [0.8, 0.5, 0.2, 0] {
            speech.setSleepTimerFadeVolume(volume, duration: 10)
            XCTAssertEqual(speech.audioEngine.outputVolume, volume, "the engine did not fade to \(volume)")
            XCTAssertFalse(speech.usingDirectMode, "the fade moved speech off the engine")
        }
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheFade, "the fade handed utterances to the synthesizer")
    }

    /// When the engine holds audio rendered from this speech in the current
    /// voice, a refused chunk is not spoken again directly: speech switches
    /// to that audio where the chunk began, where nothing is heard, as on
    /// October 7, when a chunk holding only a closing tag was refused while
    /// the whole chapter had rendered. The synthesizer that refused is let
    /// go, and the chapter goes on.
    func testARefusalSwitchesToRenderedAudioOfThisSpeech() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let second = try handedOver(1, by: recorder)
        let secondStart = chunk(at: 0, size: SpeechService.directModeFirstChunkSize).end
        // The first chunk ends: the queued second is live, and never starts.
        report(finish: first, to: speech)
        let refusing = try synthesizer(1, by: recorder)

        let lines = logLines(in: .speechTransitions) {
            report(cancel: second, to: speech)
            settle(speech.audioEngine)
        }

        XCTAssertFalse(speech.usingDirectMode, "the refused chunk was spoken again directly")
        XCTAssertTrue(speech.audioEngine.isPlaying, "the rendered audio did not start")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(finishes, 0)
        XCTAssertEqual(recorder.utterances.count, 2, "an utterance was handed to a synthesizer again")
        XCTAssertFalse(speech._directSynthesizerForTesting === refusing, "the synthesizer that refused is kept")
        XCTAssertTrue(
            lines.contains { $0.contains("DIRECT_RETRY_ENGINE: rendered audio of this speech plays on at offset=\(secondStart) ") },
            "\(lines)"
        )
        XCTAssertFalse(lines.contains { $0.contains("DIRECT_RETRY offset=") }, "\(lines)")
    }

    /// Audio rendered from another text is never switched to: the refused
    /// chunk is spoken again directly, strictly guarded, as without audio.
    func testARefusalNeverSwitchesToAnotherTextsAudio() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: "Lamps came on along the pier.", in: speech)

        report(cancel: try handedOver(0, by: recorder), to: speech)

        XCTAssertTrue(speech.usingDirectMode)
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertEqual(recorder.utterances.count, 2, "the refused chunk was not spoken again")
        XCTAssertTrue(speech.isSpeaking)
    }

    /// A strict retry refused too ends speech only when there is nothing
    /// else to play: audio rendered from this speech since the first
    /// refusal is switched to instead, at the same place, with no
    /// announcement.
    func testARefusedRetrySwitchesToAudioRenderedSince() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        var refusals = 0
        speech.onSpeechRefused = { _ in refusals += 1 }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        report(cancel: try handedOver(0, by: recorder), to: speech)
        let retry = try handedOver(1, by: recorder)
        installSilentRenderedAudio(of: Self.longText, in: speech)

        var lines: [String] = []
        let announced = recordingAnnouncements {
            lines = logLines(in: .speechTransitions) {
                report(cancel: retry, to: speech)
                settle(speech.audioEngine)
            }
        }

        XCTAssertFalse(speech.usingDirectMode)
        XCTAssertTrue(speech.audioEngine.isPlaying, "the rendered audio did not start")
        XCTAssertTrue(speech.isSpeaking, "speech ended though rendered audio could go on")
        XCTAssertEqual(refusals, 0)
        XCTAssertEqual(announced.announcements.count, 0)
        XCTAssertTrue(lines.contains { $0.contains("DIRECT_RETRY_ENGINE: rendered audio of this speech plays on at offset=\(start) ") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("DIRECT_RETRY_FAILED:") }, "\(lines)")
    }

    // MARK: - An Engine That Cannot Start

    // The engine is made to fail to start, as it does when macOS has no
    // output it can use (`_refusesToStartForTesting`), so it plays nothing.

    /// A seek in direct speech switches to the audio the engine holds of
    /// this speech; when the engine cannot start, speech goes on directly
    /// from the new place (`SEEK_ENGINE_FAILED`), as the other switches fall
    /// back, rather than showing itself speaking with neither the
    /// synthesizer nor the engine playing.
    func testASeekWhoseEngineCannotStartSpeaksDirectlyFromThere() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        speech.audioEngine._refusesToStartForTesting = true
        report(start: try handedOver(0, by: recorder), to: speech)
        let handedBeforeTheSeek = recorder.utterances.count

        speech.seek(toCharOffset: 50_000)
        settle(speech.audioEngine)

        XCTAssertTrue(speech.usingDirectMode, "speech was left on an engine that did not start")
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheSeek + 1, "nothing was spoken from the new place")
        XCTAssertEqual(
            try handedOver(handedBeforeTheSeek, by: recorder).speechString,
            chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
        XCTAssertEqual(speech.currentWordRange, NSRange(location: 50_000, length: 0))
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains { $0 == "SEEK_ENGINE_FAILED: rendered audio did not start; speaking directly at offset=50000" },
            "\(lines)"
        )
    }

    /// A refused chunk whose rendered audio cannot play, the engine failing
    /// to start, is spoken again directly from where it was refused,
    /// strictly guarded, as without rendered audio
    /// (`DIRECT_RETRY_ENGINE_FAILED`), on a fresh synthesizer.
    func testARefusalWhoseEngineCannotStartIsSpokenAgainDirectly() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        let start = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize).start
        speech.speak(Self.longText, fromCharOffset: start)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        speech.audioEngine._refusesToStartForTesting = true
        let refusing = try synthesizer(0, by: recorder)

        report(cancel: try handedOver(0, by: recorder), to: speech)
        settle(speech.audioEngine)

        XCTAssertTrue(speech.usingDirectMode, "speech was left on an engine that did not start")
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertTrue(speech.isSpeaking)
        let retry = try handedOver(1, by: recorder)
        XCTAssertEqual(
            retry.speechString,
            SpeechMarkupGuard.neutralizedStrictly(chunk(at: start, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText))
        )
        XCTAssertFalse(try synthesizer(1, by: recorder) === refusing, "the retry went to the synthesizer that refused")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(lines.contains { $0.hasPrefix("DIRECT_RETRY_ENGINE_FAILED: rendered audio did not start at offset=\(start);") }, "\(lines)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("DIRECT_RETRY offset=\(start) ") }, "\(lines)")
    }

    // MARK: - A Player Node That Raises

    // The player node is made to raise an Objective-C exception as it
    // starts, as AVFAudio does when the Mac's audio output has stopped
    // cycling (`_playerStartForTesting`). Nothing here is heard: the audio
    // is silence at volume 0.

    /// The exception AVFAudio raises when the output has stopped cycling.
    /// Nonisolated: the player node starts on the engine's own queue.
    nonisolated private static func outputStoppedException() -> NSException {
        NSException(
            name: NSExceptionName("com.apple.coreaudio.avfaudio"),
            reason: "player did not see an IO cycle",
            userInfo: nil
        )
    }

    /// Make `speech`'s engine silent, and its player node raise as it
    /// starts.
    private func makePlayerRaise(in speech: SpeechService) {
        speech.audioEngine.setVolume(0)
        speech.audioEngine._playerStartForTesting { _ in Self.outputStoppedException().raise() }
    }

    /// Silence standing for `text` rendered ahead, as a chapter's
    /// look-ahead holds it.
    private func preRenderedSilence(of text: String, for speech: SpeechService) -> AudioEngineService {
        let rendered = AudioEngineService()
        rendered._installRenderedAudioForTesting(
            signature: SpeechRenderRequest(text: text, voice: speech.currentVoice).signature,
            lasting: 5
        )
        return rendered
    }

    /// A chapter played from pre-rendered audio whose player node raises as
    /// it starts goes on as direct speech from the same place
    /// (`PRE_RENDERED_START_FAILED`), after one `SPEECH_PLAYER_EXCEPTION`
    /// line, rather than showing itself speaking over silence; nothing stays
    /// scheduled on the node.
    func testAPreRenderedStartWhosePlayerRaisesSpeaksDirectly() throws {
        let text = "The ferry left the quay at noon, and the lamps came on along the pier."
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        makePlayerRaise(in: speech)
        let rendered = preRenderedSilence(of: text, for: speech)

        let logged = logLines(in: .speechTransitions) {
            speech.usePreRenderedEngine(rendered, text: text, fromCharOffset: 10)
            settle(speech.audioEngine)
        }

        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertEqual(speech.audioEngine.scheduledSegmentAudioByteCount, 0, "slices stayed scheduled on a node that cannot play")
        XCTAssertTrue(speech.usingDirectMode, "speech was left on an engine that did not play")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(recorder.utterances.count, 1, "nothing was spoken")
        XCTAssertEqual(
            logged.filter { $0.hasSuffix("SPEECH_PLAYER_EXCEPTION: com.apple.coreaudio.avfaudio: player did not see an IO cycle") }.count,
            1,
            "\(logged)"
        )
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains("PRE_RENDERED_START_FAILED: rendered audio did not start; speaking directly at offset=10"),
            "\(lines)"
        )
    }

    /// A seek that switches to rendered audio whose player raises speaks
    /// directly from the new place (`SEEK_ENGINE_FAILED`), as for an engine
    /// that cannot start.
    func testASeekWhosePlayerRaisesSpeaksDirectlyFromThere() throws {
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        makePlayerRaise(in: speech)
        report(start: try handedOver(0, by: recorder), to: speech)
        let handedBeforeTheSeek = recorder.utterances.count

        speech.seek(toCharOffset: 50_000)
        settle(speech.audioEngine)

        XCTAssertTrue(speech.usingDirectMode)
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheSeek + 1)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(lines.contains { $0.hasPrefix("SEEK_ENGINE_FAILED:") }, "\(lines)")
    }

    /// A resume whose player raises as it starts again falls back to direct
    /// speech from where speech paused (`ENGINE_RESUME_FAILED`), and says it
    /// resumed, since speech is audible again.
    func testAResumeWhosePlayerRaisesGoesOnDirectly() throws {
        let text = "The ferry left the quay at noon, and the lamps came on along the pier."
        let (speech, recorder) = makeDirectSpeech()
        defer { speech.stop() }
        speech.audioEngine.setVolume(0)
        speech.usePreRenderedEngine(preRenderedSilence(of: text, for: speech), text: text)
        settle(speech.audioEngine)
        XCTAssertTrue(speech.audioEngine.isPlaying, "the silent audio did not start")
        speech.pause()
        XCTAssertTrue(speech.isPaused)
        makePlayerRaise(in: speech)

        // The engine shows itself resumed at once; its node raises on the
        // engine's queue, and speech goes on directly once that is known.
        let resumed = speech.resume()
        settle(speech.audioEngine)

        XCTAssertTrue(resumed, "speech did not go on")
        XCTAssertTrue(speech.usingDirectMode)
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertEqual(recorder.utterances.count, 1, "nothing was spoken again")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(lines.contains { $0.hasPrefix("ENGINE_RESUME_FAILED:") }, "\(lines)")
    }

    // MARK: - The Watchdogs

    // The watchdogs tick on timers the test ticks by hand
    // (`ManualWatchdogTimers`), so no test waits for one. The recorder's
    // synthesizer never has an utterance, so it is idle throughout.

    /// The playback watchdog, which a start arms, finding the synthesizer
    /// idle for two ticks in a row while speech should be heard, switches
    /// to audio rendered from this speech at the last word reported, and
    /// the engine plays; one idle tick is no stall.
    func testTheWatchdogSwitchesAnIdleSynthesizerToRenderedAudio() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: 300, length: 5), of: first, to: speech)
        let playbackWatchdog = try XCTUnwrap(timers.running.last, "the start armed no watchdog")
        XCTAssertEqual(timers.running.count, 1)

        timers.tick(playbackWatchdog, times: 1)
        XCTAssertTrue(speech.usingDirectMode, "one idle tick was taken for a stall")
        timers.tick(playbackWatchdog, times: 1)
        settle(speech.audioEngine)

        XCTAssertFalse(speech.usingDirectMode, "the watchdog never switched")
        XCTAssertTrue(speech.audioEngine.isPlaying, "the rendered audio did not start")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertEqual(recorder.utterances.count, 2, "direct speech went on")
        XCTAssertTrue(playbackWatchdog.isCancelled)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(lines.contains { $0.hasPrefix("DIRECT_WATCHDOG_RECOVERY: synthesizer idle without usable didFinish; switching to rendered audio at offset=300 ") }, "\(lines)")
    }

    /// When the engine cannot start, the playback watchdog's switch speaks
    /// directly from the last word reported instead
    /// (`DIRECT_WATCHDOG_ENGINE_FAILED`), and that utterance is watched in
    /// its turn until it starts.
    func testTheWatchdogSpeaksDirectlyWhenTheEngineCannotStart() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        speech.audioEngine._refusesToStartForTesting = true
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: 300, length: 5), of: first, to: speech)
        let playbackWatchdog = try XCTUnwrap(timers.running.last)

        timers.tick(playbackWatchdog, times: 2)
        settle(speech.audioEngine)

        XCTAssertTrue(speech.usingDirectMode, "speech was left on an engine that did not start")
        XCTAssertFalse(speech.audioEngine.isPlaying)
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertEqual(recorder.utterances.count, 3, "nothing was spoken again")
        XCTAssertEqual(
            try handedOver(2, by: recorder).speechString,
            chunk(at: 300, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
        XCTAssertEqual(timers.running.count, 1, "the utterance spoken again is not watched")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains("DIRECT_WATCHDOG_ENGINE_FAILED: rendered audio did not start; speaking directly at offset=300"),
            "\(lines)"
        )
    }

    /// An utterance handed to the synthesizer that neither starts, nor is
    /// cancelled, nor finishes, while speech should be heard, is spoken
    /// again from its start on a fresh synthesizer once the start watchdog
    /// has waited out its timeout, and the chapter does not end; a tick
    /// short of the timeout does nothing. Before, nothing watched such an
    /// utterance, since the watchdog armed at a start, and speech showed
    /// itself speaking in silence.
    func testAnUtteranceThatNeverStartsIsSpokenAgainOnAFreshSynthesizer() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        var finishes = 0
        speech.onUtteranceFinished = { finishes += 1 }
        let stalledChunk = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize)
        speech.speak(Self.longText, fromCharOffset: stalledChunk.start)
        let stalled = try handedOver(0, by: recorder)
        let stalling = try synthesizer(0, by: recorder)
        let startWatchdog = try XCTUnwrap(timers.running.first, "nothing watches the utterance handed over")

        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks - 1)
        XCTAssertEqual(recorder.utterances.count, 1, "the start watchdog acted before its timeout")

        timers.tick(startWatchdog, times: 1)

        XCTAssertEqual(recorder.utterances.count, 2, "the utterance that never started was not spoken again")
        XCTAssertEqual(try handedOver(1, by: recorder).speechString, stalled.speechString, "it was not spoken again from its start")
        XCTAssertFalse(try synthesizer(1, by: recorder) === stalling, "it was spoken again on the synthesizer that never started it")
        XCTAssertTrue(speech._reportsToSpeechForTesting(speech._directSynthesizerForTesting))
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(finishes, 0)
        XCTAssertTrue(startWatchdog.isCancelled)
        XCTAssertEqual(timers.running.count, 1, "the utterance spoken again is not watched")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains(
                "DIRECT_START_WATCHDOG_RECOVERY: utterance at offset=\(stalledChunk.start) chunkEnd=\(stalledChunk.end) "
                    + "never started; going on at offset=\(stalledChunk.start), recovery 1 of 2 there"
            ),
            "\(lines)"
        )
        XCTAssertTrue(lines.contains("DIRECT_SYNTH_REPLACED: fresh synthesizer after the live utterance never started"), "\(lines)")
    }

    /// The start watchdog stops as the utterance it watches starts, when
    /// the playback watchdog takes over, and as a word of it is reported,
    /// which shows that it started even had its start gone unreported, so
    /// that what is being heard is never spoken again.
    func testTheStartWatchdogStopsAsTheUtteranceStarts() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let startWatchdog = try XCTUnwrap(timers.running.first)
        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks - 1)

        report(start: try handedOver(0, by: recorder), to: speech)

        XCTAssertTrue(startWatchdog.isCancelled, "the start watchdog goes on watching an utterance that started")
        XCTAssertEqual(timers.running.count, 1, "the playback watchdog did not take over")

        // A seek hands over an utterance, which says its first word before
        // its start is heard of.
        speech.seek(toCharOffset: 50_000)
        let afterTheSeek = try XCTUnwrap(recorder.utterances.last)
        let seekWatchdog = try XCTUnwrap(timers.running.last)
        report(word: NSRange(location: 0, length: 4), of: afterTheSeek, to: speech)

        XCTAssertTrue(seekWatchdog.isCancelled, "the start watchdog goes on watching an utterance whose words are heard")
        XCTAssertEqual(timers.running.count, 1, "the playback watchdog did not take over")
        XCTAssertTrue(recorder.utterances.last === afterTheSeek, "something was spoken again")
    }

    /// A pause, however long, is no stall: the start watchdog counts only
    /// ticks in which the utterance should be heard, and starts its count
    /// again after them.
    func testAPauseBeforeTheUtteranceStartsIsNoStall() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let startWatchdog = try XCTUnwrap(timers.running.first)
        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks - 1)

        speech.pause()
        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks * 3)

        XCTAssertEqual(recorder.utterances.count, 1, "a paused utterance was spoken again")
        XCTAssertTrue(speech.isPaused)
        XCTAssertFalse(startWatchdog.isCancelled, "the pause stopped watching the utterance")
        XCTAssertFalse(speech.recentTransitionLines.lines.contains { $0.message.hasPrefix("DIRECT_START_WATCHDOG_RECOVERY") })
    }

    /// An utterance that never starts, while the engine holds audio
    /// rendered from this speech, goes on from that audio where the
    /// utterance begins, where nothing was heard.
    func testAnUtteranceThatNeverStartsGoesOnFromRenderedAudio() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText, fromCharOffset: 20_000)
        installSilentRenderedAudio(of: Self.longText, in: speech)
        let startWatchdog = try XCTUnwrap(timers.running.first)

        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks)
        settle(speech.audioEngine)

        XCTAssertFalse(speech.usingDirectMode, "the utterance that never started was not left for rendered audio")
        XCTAssertTrue(speech.audioEngine.isPlaying, "the rendered audio did not start")
        XCTAssertTrue(speech.isSpeaking)
        XCTAssertEqual(recorder.utterances.count, 1, "the utterance was spoken again directly")
    }

    /// A queued chunk the synthesizer goes on to as the chunk before it
    /// ends, and then never starts, is watched from that end and spoken
    /// again from its own start, not from the last word of the chunk
    /// before it.
    func testAQueuedChunkThatNeverStartsIsSpokenAgainFromItsStart() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        let secondStart = chunk(at: 0, size: SpeechService.directModeFirstChunkSize).end
        report(word: NSRange(location: 900, length: 4), of: first, to: speech)
        // The first chunk ends: the queued second is live, and never starts.
        report(finish: first, to: speech)
        let startWatchdog = try XCTUnwrap(timers.running.last, "nothing watches the queued chunk")
        XCTAssertEqual(timers.running.count, 1)

        timers.tick(startWatchdog, times: SpeechService.directStartWatchdogRequiredTicks)

        XCTAssertEqual(recorder.utterances.count, 3, "the queued chunk was not spoken again")
        XCTAssertEqual(
            try handedOver(2, by: recorder).speechString,
            chunk(at: secondStart, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
        XCTAssertTrue(speech.isSpeaking)
    }

    /// The start watchdog counts a tick only while direct speech should be
    /// heard: speaking, not paused, direct, and not fading.
    func testTheStartWatchdogCountsOnlyWhileSpeechShouldBeHeard() {
        XCTAssertTrue(SpeechService.shouldAwaitDirectStart(
            appIsSpeaking: true, appIsPaused: false, usingDirectMode: true, isSleepFadeActive: false
        ))
        let quietStates: [(Bool, Bool, Bool, Bool)] = [
            (false, false, true, false), // Speech stopped.
            (true, true, true, false),   // Speech is paused.
            (true, false, false, false), // Rendered audio plays.
            (true, false, true, true),   // A sleep fade plays its own segments.
        ]
        for state in quietStates {
            XCTAssertFalse(SpeechService.shouldAwaitDirectStart(
                appIsSpeaking: state.0, appIsPaused: state.1, usingDirectMode: state.2, isSleepFadeActive: state.3
            ), "\(state)")
        }
        XCTAssertGreaterThan(
            Double(SpeechService.directStartWatchdogRequiredTicks) * SpeechService.directWatchdogInterval,
            SpeechService.directStartWatchdogTimeout,
            "the watchdog does not wait out its whole timeout"
        )
        XCTAssertGreaterThan(
            Double(SpeechService.directStartWatchdogColdRequiredTicks) * SpeechService.directWatchdogInterval,
            SpeechService.directStartWatchdogColdTimeout,
            "the watchdog does not wait out its whole timeout on a fresh synthesizer"
        )
        XCTAssertGreaterThan(SpeechService.directStartWatchdogColdTimeout, SpeechService.directStartWatchdogTimeout)
    }

    /// The first utterance on a synthesizer that has not started one yet,
    /// as the service's first and every fresh one, waits the longer start
    /// timeout, since a voice still loading starts slowly; once the
    /// synthesizer has started an utterance, the next one, here after a
    /// seek, waits the ordinary timeout.
    func testTheFirstUtteranceOnANewSynthesizerWaitsLongerToStart() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        let coldWatchdog = try XCTUnwrap(timers.running.last)

        timers.tick(coldWatchdog, times: SpeechService.directStartWatchdogRequiredTicks)
        XCTAssertEqual(recorder.utterances.count, 1, "the first utterance on a new synthesizer was recovered at the ordinary timeout")

        report(start: first, to: speech)
        speech.seek(toCharOffset: 50_000)
        let handedAtTheSeek = recorder.utterances.count
        let warmWatchdog = try XCTUnwrap(timers.running.last)
        timers.tick(warmWatchdog, times: SpeechService.directStartWatchdogRequiredTicks)

        XCTAssertEqual(recorder.utterances.count, handedAtTheSeek + 1, "an utterance on a synthesizer that had started one waited longer")
        XCTAssertEqual(
            try handedOver(handedAtTheSeek, by: recorder).speechString,
            chunk(at: 50_000, size: SpeechService.directModeFirstChunkSize).words(of: Self.longText)
        )
    }

    /// Two recoveries at one place, each speaking it again on a fresh
    /// synthesizer that never starts it either, and the third stall there
    /// pauses speech at the place, the cursor kept, with nothing more handed
    /// over and nothing watched: speech never recovers in silence without
    /// end. The reader is told once, and speech says nothing over it. The
    /// line logged holds offsets only. Play speaks from the place afresh,
    /// and the place has its two recoveries again.
    func testAnUtteranceThatNeverStartsAfterTwoRecoveriesPausesSpeechThere() throws {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        var stalls = 0
        speech.onSpeechStalled = { stalls += 1 }
        let place = chunk(at: 20_000, size: SpeechService.directModeFirstChunkSize)
        speech.speak(Self.longText, fromCharOffset: place.start)

        for recovery in 1...SpeechService.directStartWatchdogRecoveriesPerPlace {
            let watchdog = try XCTUnwrap(timers.running.last, "nothing watches the utterance")
            timers.tick(watchdog, times: SpeechService.directStartWatchdogColdRequiredTicks)
            XCTAssertEqual(recorder.utterances.count, recovery + 1, "recovery \(recovery) spoke nothing again")
            XCTAssertTrue(speech.isSpeaking && !speech.isPaused)
        }
        let lastWatchdog = try XCTUnwrap(timers.running.last)
        let handedBeforeTheStop = recorder.utterances.count
        let announced = recordingAnnouncements {
            timers.tick(lastWatchdog, times: SpeechService.directStartWatchdogColdRequiredTicks)
        }

        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop, "speech recovered a third time at the place")
        XCTAssertTrue(speech.isSpeaking && speech.isPaused, "speech did not pause where the voice would not start")
        XCTAssertEqual(speech.currentWordRange, NSRange(location: place.start, length: 0), "the cursor left the place")
        XCTAssertEqual(stalls, 1, "the reader was not told once")
        XCTAssertEqual(announced.announcements, [], "speech spoke over the reader it told")
        XCTAssertTrue(timers.running.isEmpty, "a watchdog still watches the paused speech")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains(
                "DIRECT_START_STALLED: offset=\(place.start) chunkEnd=\(place.end) never started after 2 recoveries; "
                    + "speech paused there"
            ),
            "\(lines)"
        )

        XCTAssertTrue(speech.resume(), "Play did not speak again")
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop + 1)
        XCTAssertEqual(try handedOver(handedBeforeTheStop, by: recorder).speechString, place.words(of: Self.longText))
        let afterPlay = try XCTUnwrap(timers.running.last)
        timers.tick(afterPlay, times: SpeechService.directStartWatchdogColdRequiredTicks)
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop + 2, "Play did not give the place its recoveries again")
        XCTAssertFalse(speech.isPaused)
        XCTAssertEqual(stalls, 1)
    }

    /// With no reader to tell, speech that pauses where the voice would not
    /// start says why itself, once, in the pinned words.
    func testWithNoReaderSpeechSaysItselfThatTheVoiceDidNotStart() throws {
        let timers = ManualWatchdogTimers()
        let (speech, _) = makeDirectSpeech(watchdogTimers: timers)
        defer { speech.stop() }
        speech.speak(Self.longText, fromCharOffset: 20_000)

        let announced = recordingAnnouncements {
            for _ in 0...SpeechService.directStartWatchdogRecoveriesPerPlace {
                guard let watchdog = timers.running.last else { return }
                timers.tick(watchdog, times: SpeechService.directStartWatchdogColdRequiredTicks)
            }
        }

        XCTAssertTrue(speech.isPaused, "speech did not pause where the voice would not start")
        XCTAssertEqual(announced.announcements.map(\.message), [SpeechService.voiceDidNotStartAnnouncement])
        XCTAssertEqual(SpeechService.voiceDidNotStartAnnouncement, "Speech paused: the voice did not start. Press Play to try again.")
    }

    // MARK: The playback watchdog's cap per place

    /// The place the idle-cap tests begin at: the start of the word the
    /// first utterance reports.
    private static let idlePlace = 300

    /// Speech from the start of `longText` whose first utterance has started
    /// and reported a word at `idlePlace`, which the recorder's idle
    /// synthesizer then never goes on from. Returns the speech, what it was
    /// handed, the timers its watchdogs tick on, and the first utterance.
    private func makeSpeechThatReportedAWord() throws -> (SpeechService, UtteranceRecorder, ManualWatchdogTimers, AVSpeechUtterance) {
        let timers = ManualWatchdogTimers()
        let (speech, recorder) = makeDirectSpeech(watchdogTimers: timers)
        speech.speak(Self.longText)
        let first = try handedOver(0, by: recorder)
        report(start: first, to: speech)
        report(word: NSRange(location: Self.idlePlace, length: 5), of: first, to: speech)
        return (speech, recorder, timers, first)
    }

    /// Let the playback watchdog now running find the synthesizer idle for
    /// two ticks, which recovers it by speaking again; report the start of
    /// the utterance handed over, as the synthesizer would, and return it.
    /// Fails without stopping the test when nothing was spoken again.
    private func idleOnce(
        _ speech: SpeechService,
        _ recorder: UtteranceRecorder,
        _ timers: ManualWatchdogTimers
    ) throws -> AVSpeechUtterance {
        let handedBefore = recorder.utterances.count
        let watchdog = try XCTUnwrap(timers.running.last, "nothing watches the speech")
        timers.tick(watchdog, times: 2)
        XCTAssertEqual(recorder.utterances.count, handedBefore + 1, "the idle synthesizer was not recovered")
        let again = try handedOver(handedBefore, by: recorder)
        report(start: again, to: speech)
        return again
    }

    /// An utterance that goes idle at one place is recovered twice there,
    /// each time by speaking again from the same word, and the third idle
    /// pauses speech at the place, the cursor kept, with nothing more handed
    /// over and nothing watched: the restart no longer repeats without end.
    /// The reader is told once, speech says nothing over it, and the line
    /// logged holds offsets only. Play speaks from the place afresh, and the
    /// place has its two recoveries again.
    func testAnIdleSynthesizerAtOnePlaceIsRecoveredTwiceThenSpeechPausesThere() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }
        var stalls = 0
        speech.onSpeechStalled = { stalls += 1 }
        let restart = chunk(at: Self.idlePlace, size: SpeechService.directModeFirstChunkSize)

        for recovery in 1...SpeechService.directIdleWatchdogRecoveriesPerPlace {
            let again = try idleOnce(speech, recorder, timers)
            XCTAssertEqual(again.speechString, restart.words(of: Self.longText), "recovery \(recovery) spoke from another place")
            XCTAssertTrue(speech.isSpeaking && !speech.isPaused)
        }
        let lastWatchdog = try XCTUnwrap(timers.running.last)
        let handedBeforeTheStop = recorder.utterances.count
        let announced = recordingAnnouncements {
            timers.tick(lastWatchdog, times: 2)
        }

        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop, "speech recovered a third time at the place")
        XCTAssertTrue(speech.isSpeaking && speech.isPaused, "speech did not pause where the voice went idle")
        XCTAssertEqual(speech.currentWordRange, NSRange(location: Self.idlePlace, length: 0), "the cursor left the place")
        XCTAssertEqual(stalls, 1, "the reader was not told once")
        XCTAssertEqual(announced.announcements, [], "speech spoke over the reader it told")
        XCTAssertTrue(timers.running.isEmpty, "a watchdog still watches the paused speech")
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertTrue(
            lines.contains(
                "DIRECT_IDLE_STALLED: offset=\(Self.idlePlace) chunkEnd=\(restart.end) went idle after 2 recoveries; "
                    + "speech paused there"
            ),
            "\(lines)"
        )

        XCTAssertTrue(speech.resume(), "Play did not speak again")
        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop + 1)
        XCTAssertEqual(try handedOver(handedBeforeTheStop, by: recorder).speechString, restart.words(of: Self.longText))
        report(start: try handedOver(handedBeforeTheStop, by: recorder), to: speech)
        for _ in 1...SpeechService.directIdleWatchdogRecoveriesPerPlace {
            _ = try idleOnce(speech, recorder, timers)
        }
        XCTAssertFalse(speech.isPaused, "Play did not give the place its recoveries again")
        XCTAssertEqual(stalls, 1)
    }

    /// A word reported past the place shows that speech moved on: a later
    /// idle back at the place (here after a seek to it) is a new stall, with
    /// the place's two recoveries to come, where the same idles with no
    /// progress between them pause speech.
    func testAWordPastThePlaceGivesItsRecoveriesBack() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }
        var stalls = 0
        speech.onSpeechStalled = { stalls += 1 }

        _ = try idleOnce(speech, recorder, timers)
        let secondRecovery = try idleOnce(speech, recorder, timers)
        // The utterance spoken again gets past the place.
        report(word: NSRange(location: 40, length: 5), of: secondRecovery, to: speech)
        XCTAssertEqual(speech.currentWordRange?.location, Self.idlePlace + 40)
        // The listener goes back to the place, and the voice says its word.
        speech.seek(toCharOffset: Self.idlePlace)
        let afterTheSeek = try XCTUnwrap(recorder.utterances.last)
        report(start: afterTheSeek, to: speech)
        report(word: NSRange(location: 0, length: 5), of: afterTheSeek, to: speech)
        XCTAssertEqual(speech.currentWordRange?.location, Self.idlePlace)

        for _ in 1...SpeechService.directIdleWatchdogRecoveriesPerPlace {
            _ = try idleOnce(speech, recorder, timers)
        }

        XCTAssertFalse(speech.isPaused, "the place's recoveries were not given back")
        XCTAssertEqual(stalls, 0)
    }

    /// A word at the place itself is not past it: the restart speaks that
    /// word again, and going idle there is the same stall.
    func testAWordAtThePlaceKeepsItsRecoveries() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }
        var stalls = 0
        speech.onSpeechStalled = { stalls += 1 }

        _ = try idleOnce(speech, recorder, timers)
        let secondRecovery = try idleOnce(speech, recorder, timers)
        report(word: NSRange(location: 0, length: 5), of: secondRecovery, to: speech)
        XCTAssertEqual(speech.currentWordRange?.location, Self.idlePlace)
        let watchdog = try XCTUnwrap(timers.running.last)
        timers.tick(watchdog, times: 2)

        XCTAssertTrue(speech.isPaused, "a word at the place gave its recoveries back")
        XCTAssertEqual(stalls, 1)
    }

    /// An utterance's start alone does not give the recoveries back: it
    /// shows that the synthesizer can start, not that it speaks. Each
    /// restart starts and says nothing, and the third idle pauses.
    func testAStartAloneDoesNotGiveTheRecoveriesBack() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }
        var stalls = 0
        speech.onSpeechStalled = { stalls += 1 }

        _ = try idleOnce(speech, recorder, timers)
        _ = try idleOnce(speech, recorder, timers)
        let handedBeforeTheStop = recorder.utterances.count
        let watchdog = try XCTUnwrap(timers.running.last)
        timers.tick(watchdog, times: 2)

        XCTAssertEqual(recorder.utterances.count, handedBeforeTheStop, "speech recovered a third time at the place")
        XCTAssertTrue(speech.isPaused)
        XCTAssertEqual(stalls, 1)
    }

    /// Stopping speech forgets the place's recoveries: speech begun again
    /// that goes idle at the same place has its two recoveries there.
    func testStoppingSpeechForgetsTheIdleRecoveries() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }

        _ = try idleOnce(speech, recorder, timers)
        _ = try idleOnce(speech, recorder, timers)
        speech.stop()
        speech.speak(Self.longText)
        let again = try XCTUnwrap(recorder.utterances.last)
        report(start: again, to: speech)
        report(word: NSRange(location: Self.idlePlace, length: 5), of: again, to: speech)

        for _ in 1...SpeechService.directIdleWatchdogRecoveriesPerPlace {
            _ = try idleOnce(speech, recorder, timers)
        }

        XCTAssertFalse(speech.isPaused, "stopping speech kept the place's recoveries")
    }

    /// With no reader to tell, speech that pauses where the voice went idle
    /// says why itself, once, in the pinned words.
    func testWithNoReaderSpeechSaysItselfThatTheIdleVoicePaused() throws {
        let (speech, recorder, timers, _) = try makeSpeechThatReportedAWord()
        defer { speech.stop() }
        for _ in 1...SpeechService.directIdleWatchdogRecoveriesPerPlace {
            _ = try idleOnce(speech, recorder, timers)
        }
        let watchdog = try XCTUnwrap(timers.running.last)

        let announced = recordingAnnouncements {
            timers.tick(watchdog, times: 2)
        }

        XCTAssertTrue(speech.isPaused, "speech did not pause where the voice went idle")
        XCTAssertEqual(announced.announcements.map(\.message), [SpeechService.voiceDidNotStartAnnouncement])
    }

    /// The app's watchdog timer ticks on the main run loop until it is
    /// cancelled, and not after.
    func testTheRunLoopWatchdogTimerTicksUntilCancelled() {
        let ticks = OSAllocatedUnfairLock(initialState: 0)
        let timer = RunLoopWatchdogTimer(interval: 0.01) {
            ticks.withLock { $0 += 1 }
        }
        XCTAssertTrue(waitUntil(timeout: 2) { ticks.withLock { $0 } >= 2 }, "the timer did not tick on the main run loop")

        timer.cancel()
        let atCancel = ticks.withLock { $0 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        XCTAssertEqual(ticks.withLock { $0 }, atCancel, "the timer ticked after it was cancelled")
    }

    // MARK: - Benchmark

    /// What the synthesizer itself does with the two changes, muted: the
    /// first word of a 1,000-unit utterance against a 5,000-unit one (the
    /// review measured 66 and 111 ms), and the silence between two
    /// utterances when the second is queued while the first speaks against
    /// when it is handed over once the first one's end reached the main
    /// queue, as before.
    ///
    /// Opt-in, since it uses the system synthesizer: pass
    /// `TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS=1`.
    func testBenchmarkTheFirstWordAndTheChunkBoundary() throws {
        guard largeBenchmarksRequested else {
            throw XCTSkip("Uses the synthesizer; set TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS=1")
        }
        let voice = SpeechService(userDefaults: makeSandboxedPreferences("direct-chunking-benchmark")).currentVoice
        var prose = BenchmarkProse(seed: 67)
        let passage = prose.text(utf16Length: 6_000)
        // Warm the voice first, so neither measurement pays for loading it.
        _ = mutedTimings(of: [String(passage.prefix(40))], voice: voice, queued: true)

        var firstWords: [String: [Double]] = [:]
        for length in [1_000, 5_000] {
            let piece = String(passage[..<passage.index(atUTF16Offset: length)])
            firstWords["\(length)"] = (0..<3).compactMap { _ in
                mutedTimings(of: [piece], voice: voice, queued: true, stopAfterFirstWord: true).firstWords.first ?? nil
            }
        }
        // Two short utterances, about two seconds each at 500 words a minute.
        let pair = [String(passage.prefix(120)), String(passage.dropFirst(120).prefix(120))]
        let queued = mutedTimings(of: pair, voice: voice, queued: true)
        let afterTheEnd = mutedTimings(of: pair, voice: voice, queued: false)

        reportBenchmark("PERF06 direct speech", [
            "firstWordMillisecondsByFirstChunkLength": firstWords,
            "silenceBetweenChunksQueuedMilliseconds": queued.gap ?? -1,
            "silenceBetweenChunksHandedOverAfterTheEndMilliseconds": afterTheEnd.gap ?? -1,
        ])
    }

    /// How soon voices make their first sound in English, which
    /// `directModeFirstChunkSize` was measured in (`benchmarkTheFirstSound`).
    func testBenchmarkTheFirstSoundInEnglish() async throws {
        try await benchmarkTheFirstSound(in: "en-US", of: "The ferry waited at the slip. ")
    }

    /// The same in Chinese, where as many units hold more words (B164).
    func testBenchmarkTheFirstSoundInChinese() async throws {
        try await benchmarkTheFirstSound(in: "zh-CN", of: "老周推船下水。他没有回答。")
    }

    /// The same in Japanese (B164).
    func testBenchmarkTheFirstSoundInJapanese() async throws {
        try await benchmarkTheFirstSound(in: "ja-JP", of: "彼は駅へ行きました。それから帰りました。")
    }

    /// The same in Thai (B164).
    func testBenchmarkTheFirstSoundInThai() async throws {
        try await benchmarkTheFirstSound(in: "th-TH", of: "ฉันรักประเทศไทย ฝนตกหนักมาก ")
    }

    /// Prints how soon a voice of `language` makes its first sound, by the
    /// length of the text it is handed, made of `sample`: one voice of Apple's
    /// own kind and one Eloquence voice, which reads slowest. Written to
    /// memory and never heard, on GitHub only, where nobody's speech waits for
    /// it. It judges no time.
    ///
    /// It runs only when a request asks for the large benchmarks. Apple's
    /// speech frees a stopped synthesizer on Swift's shared threads, of which
    /// GitHub's Macs have three. After sixteen writes in fifteen seconds all
    /// three stood still there, waiting for other processes of Apple's
    /// (December 25, 2026), and no asynchronous test in the same host can go
    /// on after that.
    /// So each language is a test of its own, each voice is reported as soon
    /// as it is measured, and one that stays silent once isn't asked again.
    private func benchmarkTheFirstSound(in language: String, of sample: String) async throws {
        guard largeBenchmarksRequested else {
            throw XCTSkip("Uses the synthesizer; set TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS=1")
        }
        try TestMachine.skipUnlessGitHubRunner("This test has voices write speech some fourteen times")
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }.map(\.identifier)
        guard !voices.isEmpty else { throw XCTSkip("This Mac has no voice for \(language)") }
        let isEloquence = { (voice: String) in voice.contains("eloquence") }
        let long = String(repeating: sample, count: SpeechService.directModeChunkSize / sample.utf16.count + 1)
        let lengths = [300, SpeechService.directModeFirstChunkSize, SpeechService.directModeChunkSize]
        var measured = false
        for voice in [voices.first { !isEloquence($0) }, voices.first(where: isEloquence)].compactMap({ $0 }) {
            var times: [String: [Double]] = [:]
            // Warmed first, so that no length pays for loading the voice.
            guard await Self.millisecondsToTheFirstSound(of: sample, voice: voice) != nil else { continue }
            for length in lengths + lengths {
                let text = String(long[..<long.index(atUTF16Offset: length)])
                guard let time = await Self.millisecondsToTheFirstSound(of: text, voice: voice) else { break }
                times["\(length)", default: []].append(time)
                measured = true
            }
            reportBenchmark("B164 first sound of \(voice)", ["millisecondsByLength": times])
        }
        XCTAssertTrue(measured, "no voice wrote anything")
    }

    /// How long the voice takes to its first buffer with sound for `text`,
    /// written to memory and stopped there; nil when none came in 20 seconds.
    ///
    /// The write waits on a thread of its own: neither the main one, which the
    /// synthesizer's buffers come on, nor one of the few that Swift shares.
    private nonisolated static func millisecondsToTheFirstSound(of text: String, voice: String) async -> Double? {
        await OffMainWork.run {
            let synthesizer = SystemSpeechBufferSynthesizer(
                stallLimits: .init(firstBufferFloor: 20, firstBufferPerUnit: 0, betweenBuffers: 20)
            )
            let utterance = SpeechExportUtterance(text: text, voiceIdentifier: voice, rate: 0.5, pitchMultiplier: 1)
            var milliseconds: Double?
            let start = ContinuousClock.now
            _ = try? synthesizer.write(utterance, cancellation: BookExportCancellation()) { buffer in
                guard buffer.frameLength > 0 else { return }
                milliseconds = start.duration(to: .now) / .milliseconds(1)
                throw CancellationError()
            }
            return milliseconds
        }
    }

    // MARK: - The old chunking

    /// How `SpeechService.speakDirect` cut a chunk before PERF06, line for
    /// line: where it starts and ends, whether it was cut short, and its
    /// words.
    private func legacyChunk(of text: String, from charOffset: Int, chunkSize: Int) -> (start: Int, end: Int, chunked: Bool, text: String) {
        let startOffset = max(0, min(charOffset, text.utf16Length))
        let startIdx = text.index(atUTF16Offset: startOffset)
        let normalizedStartOffset = text.utf16Offset(of: startIdx)
        let remainingCount = text.utf16Length - normalizedStartOffset
        if remainingCount > chunkSize {
            var endIdx = text.index(atUTF16Offset: normalizedStartOffset + chunkSize)
            while endIdx < text.endIndex && !text[endIdx].isWhitespace {
                endIdx = text.index(after: endIdx)
            }
            return (normalizedStartOffset, text.utf16Offset(of: endIdx), true, String(text[startIdx..<endIdx]))
        } else if normalizedStartOffset > 0 {
            return (normalizedStartOffset, text.utf16Length, false, String(text[startIdx...]))
        } else {
            return (0, text.utf16Length, false, text)
        }
    }

    // MARK: - Helpers

    /// A text longer than the render limit, so speech never renders it.
    private static let longText: String = {
        var prose = BenchmarkProse(seed: 71)
        return prose.text(utf16Length: SpeechRenderCoordinator.maximumTextLength + 20_000)
    }()

    /// A text longer than the render limit made of words found nowhere in
    /// speech's log lines (`distinctWords`), so a line that held the book's
    /// words would show.
    private static let distinctText: String = {
        let sentence = "Quillwort edges the salt flats beyond the ferry slip. "
        return String(repeating: sentence, count: SpeechRenderCoordinator.maximumTextLength / sentence.utf16.count + 400)
    }()

    /// The words of `distinctText` that no log line may hold.
    private static let distinctWords = ["Quillwort", "edges", "flats", "ferry"]

    /// A text longer than the render limit with lone brackets all through
    /// it, which the default guard leaves to be spoken as "less than" and
    /// "greater than", and the strict guard makes silent.
    private static let bracketedText: String = {
        let sentence = "Count on it: 3 < 4 and 5 > 2 here, as the tide turns. "
        let repeats = SpeechRenderCoordinator.maximumTextLength / sentence.utf16.count + 400
        return String(repeating: sentence, count: repeats)
    }()

    /// The pieces random chunking texts are made of: words, spaces, line
    /// breaks, emoji, and accents written with combining marks.
    private static let alphabet = ["harbour", "quay", " ", " ", "\n", "🙂", "👍🏽", "e\u{0301}", "Caf\u{00E9}", "\t", "—", "a"]

    /// The chunk of `longText` at `offset` of at most `size` units.
    private func chunk(at offset: Int, size: Int) -> DirectSpeechChunk {
        DirectSpeechChunk.starting(at: offset, in: Self.longText, maximumLength: size)
    }

    /// A speech service with preferences of its own whose direct utterances
    /// go to the returned recorder instead of the synthesizer. The recorder
    /// notes, beside each utterance, the synthesizer speech would have
    /// handed it to, read through a seam no production code uses.
    ///
    /// Its watchdogs tick on `watchdogTimers`, which the test ticks by hand;
    /// without them they never tick, as for any speech handing its
    /// utterances to a recorder.
    private func makeDirectSpeech(
        watchdogTimers: ManualWatchdogTimers? = nil, defaults: UserDefaults? = nil, lookup: VoiceLookup = .standard
    ) -> (SpeechService, UtteranceRecorder) {
        let speech = SpeechService(userDefaults: defaults ?? makeSandboxedPreferences("direct-chunking"), voiceLookup: lookup)
        let recorder = UtteranceRecorder()
        // Weak: speech holds this closure.
        speech._directUtteranceRecorderForTesting = { [weak speech] utterance in
            recorder.utterances.append(utterance)
            recorder.synthesizers.append(speech?._directSynthesizerForTesting)
        }
        if let watchdogTimers {
            speech._watchdogTimerForTesting = { interval, tick in
                watchdogTimers.start(interval: interval, tick: tick)
            }
        }
        return (speech, recorder)
    }

    /// The utterance `recorder` received in position `index`, failing the
    /// test without stopping it when there is none.
    private func handedOver(
        _ index: Int,
        by recorder: UtteranceRecorder,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> AVSpeechUtterance {
        try XCTUnwrap(
            recorder.utterances.indices.contains(index) ? recorder.utterances[index] : nil,
            "no utterance \(index) was handed over",
            file: file,
            line: line
        )
    }

    /// The synthesizer the utterance in position `index` of `recorder`
    /// would have been handed to, failing the test without stopping it when
    /// there is none.
    private func synthesizer(
        _ index: Int,
        by recorder: UtteranceRecorder,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> AVSpeechSynthesizer {
        try XCTUnwrap(
            recorder.synthesizers.indices.contains(index) ? recorder.synthesizers[index] : nil,
            "no utterance \(index) was handed over",
            file: file,
            line: line
        )
    }

    /// Tell `speech`, as the synthesizer would, that `utterance` started, and
    /// let the main queue handle it.
    private func report(start utterance: AVSpeechUtterance, to speech: SpeechService) {
        speech.speechSynthesizer(AVSpeechSynthesizer(), didStart: utterance)
        handleQueuedCallbacks()
    }

    /// Tell `speech` that `utterance`, one speech let go of with live
    /// speech waiting behind it on the synthesizer, started, and return the
    /// timer whose next tick checks it: the start itself stops nothing, and
    /// is ignored as before (`DIRECT_START_IGNORED`).
    private func reportStaleStart(
        _ utterance: AVSpeechUtterance,
        to speech: SpeechService,
        timers: ManualWatchdogTimers,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> ManualWatchdogTimers.ManualTimer {
        let timersBefore = timers.started.count
        report(start: utterance, to: speech)
        let lines = speech.recentTransitionLines.lines.map(\.message)
        XCTAssertFalse(lines.contains { $0.hasPrefix("DIRECT_STALE_STOPPED") }, "stopped before its check: \(lines)", file: file, line: line)
        XCTAssertTrue(lines.last?.hasPrefix("DIRECT_START_IGNORED") == true, "\(lines)", file: file, line: line)
        XCTAssertEqual(timers.started.count, timersBefore + 1, "nothing checks the start", file: file, line: line)
        return try XCTUnwrap(timers.started.last, file: file, line: line)
    }

    /// Tell `speech`, as the synthesizer would, that it went on with
    /// `utterance`.
    private func report(continue utterance: AVSpeechUtterance, to speech: SpeechService) {
        speech.speechSynthesizer(AVSpeechSynthesizer(), didContinue: utterance)
        handleQueuedCallbacks()
    }

    /// Tell `speech`, as the synthesizer would, that `utterance` finished.
    private func report(finish utterance: AVSpeechUtterance, to speech: SpeechService) {
        speech.speechSynthesizer(AVSpeechSynthesizer(), didFinish: utterance)
        handleQueuedCallbacks()
    }

    /// Tell `speech`, as the synthesizer would, that `utterance` was
    /// cancelled.
    private func report(cancel utterance: AVSpeechUtterance, to speech: SpeechService) {
        speech.speechSynthesizer(AVSpeechSynthesizer(), didCancel: utterance)
        handleQueuedCallbacks()
    }

    /// Tell `speech`, as the synthesizer would, that it will speak `range`
    /// of `utterance`.
    private func report(word range: NSRange, of utterance: AVSpeechUtterance, to speech: SpeechService) {
        speech.speechSynthesizer(AVSpeechSynthesizer(), willSpeakRangeOfSpeechString: range, utterance: utterance)
        handleQueuedCallbacks()
    }

    /// Speak `texts` muted in `voice` with a synthesizer of its own: all at
    /// once when `queued`, or each after the one before finished, handed
    /// over from the main queue as direct speech did before PERF06. Returns
    /// each utterance's first-word time from when speaking began, and the
    /// silence between the first's end and the second's first word.
    private func mutedTimings(
        of texts: [String],
        voice: AVSpeechSynthesisVoice?,
        queued: Bool,
        stopAfterFirstWord: Bool = false
    ) -> (firstWords: [Double?], gap: Double?) {
        let synthesizer = AVSpeechSynthesizer()
        let probe = SpeechEventProbe()
        synthesizer.delegate = probe
        let utterances = texts.map { text -> AVSpeechUtterance in
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            utterance.rate = SpeechService.rateForWPM(500)
            utterance.volume = 0
            utterance.prefersAssistiveTechnologySettings = false
            return utterance
        }
        guard let first = utterances.first else { return ([], nil) }
        let began = ContinuousClock.now
        if queued {
            utterances.forEach(synthesizer.speak)
        } else {
            // As before: the next utterance is handed over once the end of
            // the one before has reached the main queue.
            for (previous, next) in zip(utterances, utterances.dropFirst()) {
                probe.handOver(next, to: synthesizer, after: previous)
            }
            synthesizer.speak(first)
        }
        let last = utterances.last.map(ObjectIdentifier.init)
        _ = waitUntil(timeout: 30) {
            stopAfterFirstWord ? probe.firstWord(of: first) != nil : probe.finish(of: last) != nil
        }
        synthesizer.stopSpeaking(at: .immediate)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        synthesizer.delegate = nil

        func milliseconds(_ from: ContinuousClock.Instant, _ to: ContinuousClock.Instant) -> Double {
            let elapsed = from.duration(to: to)
            return Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15
        }
        let firstWords = utterances.map { probe.firstWord(of: $0).map { milliseconds(began, $0) } }
        var gap: Double?
        if let second = utterances.dropFirst().first,
           let firstEnd = probe.finish(of: ObjectIdentifier(first)),
           let secondWord = probe.firstWord(of: second) {
            gap = milliseconds(firstEnd, secondWord)
        }
        return (firstWords, gap)
    }
}

// MARK: - Test doubles

/// The timers direct speech's watchdogs tick on, ticked by the test by hand
/// in place of the main run loop's (`SpeechService._watchdogTimerForTesting`),
/// so no test waits for a watchdog. Used only on the main thread.
final class ManualWatchdogTimers {
    /// One timer: the tick it calls, and whether it was cancelled.
    final class ManualTimer: SpeechWatchdogTimer {
        /// What the timer calls at each tick.
        let tick: @Sendable () -> Void
        /// Whether the watchdog cancelled it.
        private(set) var cancelledOnMainThread: Bool?
        var isCancelled: Bool { cancelledOnMainThread != nil }

        init(tick: @escaping @Sendable () -> Void) {
            self.tick = tick
        }

        func cancel() {
            cancelledOnMainThread = Thread.isMainThread
        }
    }

    /// Every timer started, oldest first.
    private(set) var started: [ManualTimer] = []

    /// The timers not cancelled, oldest first.
    var running: [ManualTimer] { started.filter { !$0.isCancelled } }

    /// Start a timer that calls `tick`, as the watchdogs ask.
    func start(interval: TimeInterval, tick: @escaping @Sendable () -> Void) -> SpeechWatchdogTimer {
        let timer = ManualTimer(tick: tick)
        started.append(timer)
        return timer
    }

    /// Tick `timer` `count` times, as the run loop would once every
    /// interval, stopping once it is cancelled.
    func tick(_ timer: ManualTimer, times count: Int) {
        for _ in 0..<max(0, count) where !timer.isCancelled {
            timer.tick()
        }
    }
}

/// Keeps every utterance direct speech hands over, in place of the
/// synthesizer, in order, and beside each the synthesizer it would have
/// reached. Used only on the main thread.
private final class UtteranceRecorder {
    var utterances: [AVSpeechUtterance] = []
    /// The synthesizer each utterance would have been handed to, by
    /// position; nil when speech was gone, which no test lets happen.
    var synthesizers: [AVSpeechSynthesizer?] = []
}

/// A synthesizer and the utterance the benchmark hands it on the main
/// queue, as direct speech did before PERF06. `@unchecked Sendable`: carried
/// from the synthesizer's thread to the main queue, which alone uses them
/// from then on.
private struct HandOff: @unchecked Sendable {
    let synthesizer: AVSpeechSynthesizer
    let utterance: AVSpeechUtterance
}

/// Hears, on whatever thread the synthesizer calls it, when each utterance
/// says its first word and when it finishes, by utterance identity, and
/// hands the synthesizer the utterance registered to follow one that
/// finishes, from the main queue. Holds nothing but its locks.
private final class SpeechEventProbe: NSObject, AVSpeechSynthesizerDelegate {
    /// First words and finishes so far, kept under this lock.
    private let events = OSAllocatedUnfairLock<(words: [ObjectIdentifier: ContinuousClock.Instant], finishes: [ObjectIdentifier: ContinuousClock.Instant])>(
        initialState: ([:], [:])
    )
    /// What to hand over when an utterance finishes, by its identity.
    private let followUps = OSAllocatedUnfairLock<[ObjectIdentifier: HandOff]>(initialState: [:])

    /// Hand `next` to `synthesizer` from the main queue once `previous`
    /// finishes, as direct speech did before PERF06.
    func handOver(_ next: AVSpeechUtterance, to synthesizer: AVSpeechSynthesizer, after previous: AVSpeechUtterance) {
        let handOff = HandOff(synthesizer: synthesizer, utterance: next)
        let previousID = ObjectIdentifier(previous)
        followUps.withLock { $0[previousID] = handOff }
    }

    /// When `utterance` said its first word, if it has.
    func firstWord(of utterance: AVSpeechUtterance) -> ContinuousClock.Instant? {
        let id = ObjectIdentifier(utterance)
        return events.withLock { $0.words[id] }
    }

    /// When the utterance `id` names finished, if it has.
    func finish(of id: ObjectIdentifier?) -> ContinuousClock.Instant? {
        guard let id else { return nil }
        return events.withLock { $0.finishes[id] }
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let now = ContinuousClock.now
        let id = ObjectIdentifier(utterance)
        events.withLock { if $0.words[id] == nil { $0.words[id] = now } }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let now = ContinuousClock.now
        let id = ObjectIdentifier(utterance)
        events.withLock { $0.finishes[id] = now }
        if let handOff = followUps.withLock({ $0.removeValue(forKey: id) }) {
            DispatchQueue.main.async { handOff.synthesizer.speak(handOff.utterance) }
        }
    }
}
