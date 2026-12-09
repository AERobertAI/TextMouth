# The speech engine's queue
<!-- id: media-playback-engine-queue; keys: B48, SpeechEngineQueue, AUDIO_ENGINE_STUCK, stuck output, frozen window, AirPods, main thread; src: TextMouth/Services/SpeechEngineHardware.swift, TextMouth/Services/AudioEngineService.swift -->

Part of [Media playback](media-playback.md).

## Calls into the audio hardware
<!-- id: speech-engine-queue-calls; keys: SpeechEngineQueue, SpeechEngineHardware, AVAudioEngine, player node, serial queue, pauseEngine, engine graph; src: TextMouth/Services/SpeechEngineHardware.swift, TextMouth/Services/AudioEngineService.swift, TextMouth/Services/SpeechService.swift, TextMouth/Services/NowPlayingService.swift -->

Every call into AVAudioEngine and the nodes that rendered speech plays through runs on one serial queue of the engine's own, SpeechEngineQueue, and never on the main thread.
A start, a stop, and a pause wait on the audio output, and a stuck output once froze the window on a Play (B48).
The doc comment of SpeechEngineHardware lists each call that left the main thread, and why none needs it.

- Owner: AudioEngineService, which holds the hardware behind the SpeechEngineHardware protocol (AVSpeechEngineHardware in the app, a stand-in in tests) and the queue.
  The main thread hands a call over (hand(_:_:)) and goes on; it never waits for the hardware.
  The queue runs the calls one at a time in the order they were handed over, so a sleep fade's stop reaches the hardware before the volume is restored.
- The graph is built on the queue too (requestGraph(), which prepareGraph() calls), and RenderedSpeechFeeder's work runs there; the player node's reports are handed to the queue without waiting for it.
- What the engine shows to the reader (isPlaying, isPaused, the play's generation) stays on the main thread.
  It is set as each call is handed over, and put right from the call's result when that comes back to the main queue (play(fromCharOffset:ifNotStarted:), resume(ifNotResumed:)).
  A play or a resume that did not start goes on to the fallbacks it had before, which speak directly (ENGINE_RESUME_FAILED, SEEK_ENGINE_FAILED, RESUME_SWITCH_FAILED).
- Where the player node stands is sampled on the queue and read from the last sample (currentCharOffset()), so it is about one position tick, 0.1 s, old.
- The one wait on the queue is the iPhone's pauseEngine(): the audio session is let go straight after it, and Apple requires the audio to have stopped, so the main thread waits at most `sessionDeactivationWaitLimit`, 1 s.
- Left on the main thread: Now Playing's calls, and the CoreAudio reads of the route monitor in NowPlayingService, which read the list of devices and not the stuck one.
- A change of the hardware's format, which stops the engine, comes from AVFAudio on its own queue and is handed to the engine's queue, where whether the engine still runs is read.
  It is logged on both platforms (AUDIO_ENGINE_CONFIGURATION_CHANGED).
  On the iPhone a play under way ends, and speech plays on from its place.
  The Mac leaves the play to the reader's route monitor, which pauses when the output device goes away.

## A call that does not return
<!-- id: speech-engine-stuck-call; keys: AUDIO_ENGINE_STUCK, stuck limit, five seconds, let go, SPEECH_PAUSED_AUDIO_OUTPUT_STUCK, ENGINE_LET_GO, PLAYBACK_PAUSED_AFTER_AUDIO_OUTPUT_STUCK, Speech paused; src: TextMouth/Services/SpeechEngineHardware.swift, TextMouth/Services/AudioEngineService.swift, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel.swift -->

A call that has not returned `SpeechEngineQueue.defaultStuckLimit`, 5 s, after the queue began it is stuck.
The limit is twice the slowest known build of the engine's graph, 2.5 s with the audio system cold (PERF08), so a slow first start is never taken for a stuck one.
Each call is timed alone, from when the queue began it, so the time it waited behind earlier calls is theirs.
A watch on a queue of its own, off the main thread, times the call under way.

The queue reports a stuck call once, on the main queue, and is let go of:
- every later hand-over is dropped, since it could only wait behind the stuck call;
- a call still waiting is skipped should the stuck one ever return;
- a call that waited on a step checks isLetGo and goes no further, so a seek or play stuck part-way never starts the old engine's player (feed(_:), startIfStopped(for:refusesToStart:));
- a start that returns after the engine was let go of counts as failed, and an engine it started is stopped.

AudioEngineService.engineCallStuck(_:) logs AUDIO_ENGINE_STUCK once, with the call's name and how long it had been under way, shows the engine stopped, and tells its owner (onOutputStuck).
SpeechService.engineOutputStuck(_:call:) acts only for its own engine, and lets go of it: a render under way is cancelled, and the next render makes a fresh engine.
Play does not start a fresh engine at once, since an output still stuck would hold its start too and the listener would wait out the limit again, while direct speech does not wait on the engine.
- Speech that was on the engine, playing or paused, pauses at the place last heard (SPEECH_PAUSED_AUDIO_OUTPUT_STUCK), with the cursor there.
  Play then speaks directly from that place (pendingDirectSeekOffset).
- The reader makes the pause its own (showPlaybackPausedAfterAudioOutputStuck(), PLAYBACK_PAUSED_AFTER_AUDIO_OUTPUT_STUCK in the debug log): Play shows, Now Playing shows the book paused, and a sleep timer's countdown waits.
  It sets the error message and announces it once (SpeechService.audioOutputStuckAnnouncement, in all 24 languages): "Speech paused: the audio output is not responding.
  Press Play to try again."
  With no reader, speech announces it itself.
- Speech off the engine is left as it was, with one ENGINE_LET_GO line: direct speech goes on, and speech stopped while the call was under way stays stopped.

Each engine start and each remote command are logged too, so a future stall can be pinned to a call (see [the diagnostic logs](logs.md#how-the-logs-are-observed)).

## What the queue leaves
<!-- id: speech-engine-queue-limits; keys: repeated word, voice change, B29, stale place, blocked thread, sleep fade, 0.1 s; src: TextMouth/Services/SpeechService.swift, TextMouth/Services/AudioEngineService.swift -->

- A voice change while rendered audio plays reads the engine's place for the word it leaves (leaveRenderedAudioOfAnotherVoice(), B29), and that place is up to 0.1 s old.
  The new voice may say the word just begun again.
  An exact place would need the change to happen asynchronously, after the engine's queue answers.
- The sleep timer fade's end keeps a place that old too (stopAfterFadePreservingPosition()); the faded tail is inaudible, so nothing heard repeats.
- A stuck call keeps its play's rendered audio and one blocked thread until it returns, one of each for every stall.
- Each start's length is logged (AUDIO_ENGINE_START_ENDED), so the 5 s limit can be checked against real starts.

## Tests of the engine's queue
<!-- id: speech-engine-queue-tests; keys: SpeechEngineQueueTests, StandInSpeechEngineHardware, SpeechEngineTestSupport, settle, installSilentRenderedAudio, hosted bundle, speech area; src: TextMouthProductionTests/SpeechEngineQueueTests.swift, TextMouthProductionTests/SpeechEngineTestSupport.swift, TextMouthProductionTests/AudioTestFixtures.swift, Scripts/test/areas.conf -->

SpeechEngineQueueTests (the `speech` area) shows:
- that every call returns at once while the hardware is stuck;
- that a fade's stop reaches the hardware before the volume is restored;
- that a stuck call is reported once and the engine let go of;
- that each call is timed from its own start;
- and that speech on a stuck engine pauses where it was and Play speaks directly.

Its hardware is StandInSpeechEngineHardware: the real engine, but for a start that, where a test says so, waits as one into a stuck output does and then fails.
Nothing is heard: an engine that starts plays silence at volume 0, and direct speech goes to a recorder.
Each test lets its stand-in's start return and waits for the engine's queue before it ends, so no call of one test runs, or logs, during another.

SpeechEngineTestSupport.swift holds the helpers the hosted tests of speech use: settle(_:), which waits until the engine's queue has run every call and then for a turn of the main queue, and installSilentRenderedAudio(of:in:).
They name the app's own types, so only the hosted bundle compiles them.
AudioTestFixtures.swift, where they began, is shared with the host-free bundle, which could not link them.
