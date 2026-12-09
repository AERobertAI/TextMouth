# An audiobook's pitch
<!-- id: media-playback-audio-pitch; keys: FR81, AudioPitchTap, MTAudioProcessingTap, AUNewTimePitch, time-pitch unit, audio mix, pitch tap, 93 ms; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPitch.swift, TextMouth/Services/AudioPlaybackService.swift -->

Part of [Media playback](media-playback.md).
An audiobook's pitch is its own, apart from the voice's: how it is set and kept is in [Preferences](preferences.md#the-default-audiobook-speed-and-pitch).

## The tap that shifts the pitch
<!-- id: audio-pitch-tap; keys: MTAudioProcessingTap, AUNewTimePitch, real-time thread, AVAudioMix, setPitch, PreEffects, pitchCents; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPitch.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/Services/AudioEngineService.swift -->

`AVQueuePlayer` has no pitch control, and its speed keeps the pitch, so a pitch is made by a processing tap in each item's audio mix (`AudioPitchTap`): Apple's time-pitch unit (AUNewTimePitch, which speech's engine shifts its pitch with too) run at rate 1, before the player's own effects.
The unit shifts the recording by the cents `AudioEngineService.pitchCents(for:)` gives, and the player keeps the speed, the seeking, and the queue.

- `AudioPlaybackService.setPitch(_:)` normalizes the pitch (`AudioPitch.normalized(_:)`: 0.5 to 2 on the speed's grid of 0.05), gives the loaded file's item and the following file's one tap each unless the pitch is 1, and sets a tap already there.
  At pitch 1 an item is made with no tap, so a book never given a pitch plays as it did before.
  Back at 1, an item keeps its tap at 0 cents until the next file, since taking it out would jump the audio by the unit's latency.
- The tap is made at once, and joins the item's mix once its audio track is loaded: a mix's parameters reach only the track they name, so a mix with no track, or another, leaves the audio as it is (measured).
  A file with no audio track gets no mix.
- The unit is set up in prepare for the audio's format, and every buffer is allocated there and freed in unprepare.
  Process runs on AVFoundation's real-time audio thread and touches only raw memory: no allocation, no lock, no Swift object, no actor.
  A new pitch reaches the unit as a parameter, which an audio unit lets another thread change while it renders.
- A jump in the item's time over 5 ms (`jumpTolerance`: a seek, or a resume from elsewhere) empties the unit, so nothing from before the jump is heard after it.
- Audio the unit cannot be set up for passes through unchanged, and `AUDIO_PITCH_BYPASSED` is logged; so is a system with no unit.
  A failed render plays that slice at its own pitch and a failed fetch gives silence; both are counted, and `AUDIO_PITCH_FAULTS` is logged once, as the tap is finalized (see [Logs](logs.md)).
- A pitch tap is dropped with its item: `forgetPitchTaps(of:)` runs as a file named to follow is dropped (`dropFollowingFile`, which the reader reaches at each Play, skip, and chapter start of a multi-file book) and forgets the taps of items that are gone.
  The item's mix holds its tap while AVFoundation holds the item, and the tap's finalize frees the unit after both.
- The reader keeps the pitch in `audioPitch` and writes it through `setAudioPitch(_:)`, which stores it in `Book.localPitch`, the field a text book's voice pitch uses; `ReaderViewModel+VoiceAndSpeed` never gives an audiobook's `localPitch` to the voice (Where Am I? and the other spoken words).

## What the unit's latency costs
<!-- id: audio-pitch-latency; keys: 93 ms, 85 ms, 4096 frames, latency, delay, lost tail, AirPlay, AirPods; status: incomplete; issues: FU47; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPlaybackService.swift -->

The unit holds back 4,096 frames, 93 ms at 44.1 kHz and 85 ms at 48 kHz (measured), and the tap does not make up for it: a tap can fetch no more of its source in one call than the most frames a call asks for, 4,096 again.
Only an item with a tap pays it, which is a book at a pitch other than 1:
- what is heard runs behind the player's clock, so the saved place, Where Am I?, bookmarks, the chapter shown, and the transcript following are that far ahead of what was heard;
- a jump starts with that much silence, and a resume can skip up to that much;
- the last 93 ms of each file stay in the unit and are never heard, and so does the end of a DAISY clip that does not run on into the next within 5 ms.

Making up for it is not built (FU47): about 25 lines in `AudioPlaybackService` to report the heard time, about 30 in `AudioPitchTap` to play out the unit's tail, and about 80 test lines (the checker's estimate).
Only the tail's fix can be tested on GitHub.
Not checked: a route change such as an AirPods switch (read as restarting the unit, which skips up to 93 ms and adds 93 ms of silence), and AirPlay (read as rendering on the Mac, so the tap runs).

## How it is tested
<!-- id: audio-pitch-tests; keys: AudioPitchTapTests, AudioPitchPlaybackTests, offline render, AVAssetReaderAudioMixOutput, runner-skips.conf, make check, silent files; status: incomplete; issues: FU47; src: TextMouthProductionTests/AudioPitchTapTests.swift, TextMouthProductionTests/AudioPitchPlaybackTests.swift, Scripts/agents/runner-skips.conf, TextMouthProductionTests/BookGlobalDefaultsTests.swift -->

- `AudioPitchTapTests` measure the pitch offline, through an `AVAssetReaderAudioMixOutput` with the player's own mix: a 440 Hz tone comes out at 880 Hz at 2, 220 at 0.5, 660 at 1.5, and 550 at 1.25, with its length kept and every frame rendered once, in mono and stereo, CAF and AAC, at 8 to 48 kHz.
  A seek resets the unit once.
  They pass on GitHub.
- The six `AudioPitchPlaybackTests` play silent files through the player and count what the tap's own callback did: a play through, the next file, a seek, a pause and a resume, speed 2, and a pitch set while playing.
  GitHub's Macs prepare a tap and never call it, since they start no audio output, and a playing queue there never moves on, so the six are in `runner-skips.conf` and run only at the Mac's make check.
  None can catch a wrong pitch, and none has run anywhere they could pass (FU47).
- Taps let go with their items: `testAFileNamedAgainLetsGoOfTheTapOfTheItemItTookOff` runs on GitHub; the half where items go after the queue moves on has no test there, nor has the `AUDIO_PITCH_FAULTS` line being written (`testAnyOneFaultCountIsAFaultForTheLog` pins the decision and the words).
- When the player never calls a tap, its time stops, the stall check stops playback after about 8 to 10 seconds, and the alert says "Playback stopped: the audio stopped responding.
  Press Play to try again; if it stops again, quit and reopen TextMouth."
  The watchdog is in [Media playback](media-playback.md#audio-playback-watchdog).
