# Speech starts after a stop or a pause
<!-- id: media-playback-speech-stops; keys: B53, stale start, refused stop, paused start, same turn; src: TextMouth/Services/SpeechService.swift -->

Part of [Media playback](media-playback.md).

## Utterances speech let go of
<!-- id: speech-utterances-let-go; keys: B53, stale start, refused stop, paused start, stopRefused, handedUtterances, DIRECT_STALE_STOPPED, DIRECT_PAUSED_START_STOPPED; src: TextMouth/Services/SpeechService.swift, TextMouthProductionTests/SpeechDirectChunkingTests.swift, TextMouthProductionTests/CompletionGenerationTests.swift, TextMouthProductionTests/SpeechStopSameTurnProbeTests.swift; status: incomplete; issues: FU38 -->

A stop or a pause sent to the synthesizer before it reports itself speaking returns false and does nothing (B53, measured on GitHub's runner, train 1207-0325).
The synthesizer starts the utterance it was handed 4 to 11 ms later, speaks it to its end, and a text spoken after the stop waits behind it.
A stop sent after the start returns true and holds.
Direct speech never switches to the engine for this, and every callback comes on the main thread.

- Speech keeps each utterance it hands a synthesizer (`handedUtterances`) until the synthesizer reports its end.
  `stopDirectSynthesizer()` marks every one still held as let go of before it sends the stop, and marks them `stopRefused` when the synthesizer says it stopped nothing (`sendStop(to:)`).
- A start heard for an utterance let go of is stopped (`stopLetGoUtterance(_:)`, DIRECT_STALE_STOPPED, with offset and length, never words):
  - at once, on a synthesizer speech has replaced, or on the current one when speech holds nothing on it (stopped, paused after a seek, or playing rendered audio);
  - at once after a refused stop, even ahead of live speech, which is handed over again;
  - otherwise at the next watchdog tick (`checkLetGoStart(_:)`, 0.5 s) when it is still kept, since a stop would take the live speech behind it from the queue too.
    Live speech is then handed over again, or a paused place is kept for Play.
- Paused speech stays paused.
  A start heard while speech shows itself paused stops the synthesizer and keeps the live utterance's start in `pendingDirectSeekOffset` for Play, as a seek while paused does (`stopStartWhileShownPaused()`, DIRECT_PAUSED_START_STOPPED).
  A pause sent again at that start returned true and did not hold (train 1207-0721), so it is not used.
- A continue heard while paused and before the live utterance's start changes nothing.
  After the start it is Play's own, and clears the pause.
- Each line ends with what the synthesizer did with the stop: "synthesizer stopped", or "synthesizer said it stopped nothing".

The tests: `SpeechDirectChunkingTests` and `CompletionGenerationTests` through a recorder, with `_directStopRefusedForTesting` for what the stop answers, and `SpeechStopSameTurnProbeTests` with the real synthesizer, on GitHub only.
Not covered (FU38):
- the synthesizers of Where Am I, Speak Info, and the voice previews, which have the same refused stop;
- a delegate freed while its synthesizer speaks: replaced synthesizers keep the service as their delegate, and `deinit` only calls `stop()`, which can crash the app as five probes did in teardown (unmeasured for the app);
- under a main queue stalled for over 0.5 s, the tick could stop live speech that had started, and its first words would be heard twice with the place kept (a reading, not measured).
