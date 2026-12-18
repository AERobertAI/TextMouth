# Speech starts after a stop or a pause
<!-- id: media-playback-speech-stops; keys: B53, stale start, refused stop, paused start, same turn; src: TextMouth/Services/SpeechService.swift -->

Part of [Media playback](media-playback.md).

## Utterances speech let go of
<!-- id: speech-utterances-let-go; keys: B53, stale start, refused stop, paused start, stopRefused, handedUtterances, DIRECT_STALE_STOPPED, DIRECT_PAUSED_START_STOPPED; src: TextMouth/Services/SpeechService.swift, TextMouthProductionTests/SpeechDirectChunkingTests.swift, TextMouthProductionTests/CompletionGenerationTests.swift, TextMouthProductionTests/SpeechStopSameTurnProbeTests.swift; status: incomplete; issues: FU38 -->

A stop or a pause sent to the synthesizer before it reports itself speaking returns false and does nothing (B53, measured on GitHub's runner, train 1207-0325).
The synthesizer starts the utterance it was handed 4 to 11 ms later, speaks it to its end, and a text spoken after the stop waits behind it.
A stop sent after the start returns true and holds.
Every callback of the synthesizer was heard on the main thread.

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
A main queue stalled for over half a second could still let the tick stop live speech and repeat the first words without losing the place.
This has not been measured.

## Synthesizers outside speech
<!-- id: synthesizers-outside-speech; keys: FU38, StoppableSynthesizer, SynthesizerKeeper, LET_GO_START_STOPPED; src: TextMouth/Services/StoppableSynthesizer.swift, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/LibraryInfoSpeaker.swift, TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift, TextMouth/Phone/PhoneSettingsVoicePreview.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouthProductionTests/StoppableSynthesizerTests.swift, TextMouthProductionTests/StoppableSynthesizerSpeechTests.swift -->

Where Am I?, Speak Info and voice previews speak through a `StoppableSynthesizer`.
A stop releases the current system synthesizer and the next utterance uses a fresh one.
If the old one starts speaking anyway, its delegate, `SynthesizerKeeper`, stops it again and logs LET_GO_START_STOPPED.
The keeper forwards reports on the main thread.
It holds each utterance until its finish, a later start, cancellation after an accepted stop or a system cancellation.
When the owner goes away, the keeper retains itself and the synthesizer until the last report.
`SpeechService` uses a keeper too and releases each synthesizer still holding an utterance in `deinit`.
