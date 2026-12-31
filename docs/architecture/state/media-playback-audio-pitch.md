# An audiobook's pitch
<!-- id: media-playback-audio-pitch; keys: FR81, AudioPitchTap, MTAudioProcessingTap, AUNewTimePitch, time-pitch unit, audio mix, pitch tap, 93 ms; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPitch.swift, TextMouth/Services/AudioPlaybackService.swift -->

Part of [Media playback](media-playback.md).
An audiobook's pitch is its own, apart from the voice's: how it is set and kept is in [Preferences](preferences.md#the-default-audiobook-speed-and-pitch).

## Audiobook playback and its failures
<!-- id: audiobook-playback-failures; keys: audio player, M4B, MP3, chapter end, retry, DAISY, stopped responding; src: TextMouth/Services/AudioPlaybackService.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Services/SleepTimerService.swift -->

Audiobook playback, and its failures.

- Owner: each reader's AudioPlaybackService, which plays files with an AVQueuePlayer at a speed held to the steps AudioSpeed.normalized(_:) allows.
  A chapter is a whole file, a time range within one, or, in a segmented book such as a DAISY audiobook, a section (AudioSegment) holding a list of clips, each a time range of a file.
  The service's playClips(_:fromChapterTime:) plays a section's clips one after another as one chain (AudioClipChain), timed from the chapter's start whichever clip and file are playing.
  DAISYAudioConverter (Parsers/DAISYParser+Audio.swift) gathers every clip a heading plays, up to the next heading and across files, when the book is imported, and the content index records and validates every clip.
  The service's setFileAfterCurrent(_:) names the file that plays after the loaded one, so that at the loaded file's end the player rolls straight on into it rather than starting a new player.
  The name is forgotten on any load, clip end, stop, or failure, and never queued during a clip chain.
  A file named with under 0.1 s of real time left in the loaded file is not queued but played by the next chapter's own load on a new player, and one named before that length is known waits for it (`AudioFollowingFilePolicy`, B67).
  AVFoundation's queue lost a file inserted 7 ms before an item's end, a race Apple documents nothing for; the 0.1 s is a guess, and the policy's comment has the measurements.
  The reader names the next chapter's file as each chapter's audio starts, and again as this reader's sleep timer is set or cancelled (nameFileAfterCurrentChapter()), in a multi-file audiobook only, whose chapters are whole files, and only while its own chapter's file plays.
  It names none where playback may have to stop or wait at the chapter's end (fileAfterCurrentChapter):
  - at the last chapter,
  - while this reader's sleep timer stops playback at the chapter's end, as one set for the end of the heading does in an audiobook, whose every chapter begins with its heading (SleepTimerService.stopsPlaybackAtChapterEnd(endingTheHeading:endingTheBook:ownedBy:)),
  - or when the next chapter's file is only in the cloud (chapterHasFileOnlyInCloud(_:)).
  The reader takes the next chapter in the same turn of the main queue in which the service reports the end and adopts the queued file, and the service ignores that file's clock until then, so the cursor never runs back to the start of the chapter that ended.
  A file named while it was on this Mac that has gone back to the cloud by its turn is stopped as its chapter begins, and the chapter downloads first, as any chapter only in the cloud does.
  Every file opens as an AVURLAsset with precise duration and timing (AudioPlaybackService.playerAssetOptions(for:), AVURLAssetPreferPreciseDurationAndTimingKey, ST06): without it,
  - a variable-bit-rate MP3 made without a Xing header has a duration estimated from its size and its first frames,
  - and seeks land seconds from where they were asked,
  - and seekPlayer clamps to the shorter duration, which moved a saved place back.
  Measured on a 3-hour pink-noise MP3 of that kind, the estimate was 78 seconds short and loaded in 1 to 18 ms, while precise timing loaded in a median 0.13 seconds; with a Xing header the two agree.
  The url stays a parameter so that a size limit could return, decided in that one place.
- Who may write it: the reader (playAudioChapter, setAudioSpeed, setAudioPitch, retryAudioPlayback).
  An audiobook's pitch is made by a tap in each item's audio mix, which holds 93 ms of the sound back (see [What the unit holds back](#what-the-unit-holds-back)).
- How others observe it: what plays ends once.
  Every load, play from a time, seek, stop, and finish begins a new play (AudioPlaybackGeneration), and AudioEndNoticePolicy judges each of AVFoundation's end-of-file notices by the generation and the playhead read when it was posted.
  - The notice ends the play under way;
  - or it is held while playback is paused, and finishes the play when it resumes;
  - or it is ignored, when it was posted during an earlier play;
  - or, as the late end of an earlier playthrough of the same file, it is ignored while the play under way starts again on a fresh player.
  onPlaybackFinished is called once for each play that runs to its end, never while paused.
  A file that cannot be played is reported through one channel, AudioPlaybackService.failure (an AudioPlaybackFailure naming the file) and onPlaybackFailed, and never also as finished.
  Playback stops where it was, and the reader publishes audioPlaybackFailure, which shows an alert with Retry.

## The tap that shifts the pitch
<!-- id: audio-pitch-tap; keys: MTAudioProcessingTap, AUNewTimePitch, real-time thread, AVAudioMix, setPitch, PostEffects, runAtPlaybackSpeed, pitchCents; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPitch.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/Services/AudioEngineService.swift -->

`AVQueuePlayer` has no pitch control, and its speed keeps the pitch, so a pitch is made by a processing tap in each item's audio mix (`AudioPitchTap`): Apple's time-pitch unit (AUNewTimePitch, which speech's engine shifts its pitch with too) run at rate 1, after the player's own effects.
Before them, the tap held the player's clock at each play, seek, move to the next file, change of speed, and pitch set while playing: after a play it first moved at 0.7 s at 44.1 kHz and 1.5 s at 8 kHz, against 0.5 s with no tap (measured).
The unit shifts the audio as it plays, at the player's speed, by the cents `AudioEngineService.pitchCents(for:)` gives, and the player keeps the speed, the seeking, and the queue.

- `AudioPlaybackService.setPitch(_:)` normalizes the pitch (`AudioPitch.normalized(_:)`: 0.5 to 2 on the speed's grid of 0.05), gives the loaded file's item and the following file's one tap each unless the pitch is 1, and sets a tap already there.
  At pitch 1 an item is made with no tap, so a book never given a pitch plays as it did before.
  Back at 1, an item keeps its tap at 0 cents until the next file, since taking it out would jump the audio by the unit's latency.
- The tap is made at once, and joins the item's mix once its audio track is loaded: a mix's parameters reach only the track they name, so a mix with no track, or another, leaves the audio as it is (measured).
  A file with no audio track gets no mix.
- No player runs an item whose tap has yet to join its mix.
  Every run of the player (a play, a resume, a seek or change of speed while playing, a stall's restart) goes through `runAtPlaybackSpeed()`, which holds it while the tap of the loaded file's item, or of the item the player renders as the queue moves on, has yet to join.
  A tap given to an item the player runs through, as a first pitch is set while a file plays, holds the player at rate 0 until it joins, and arms the watchdog's start check as a play does.
  The join of a tap that held the player runs it at the speed set meanwhile, unless playback was paused or another tap still holds it (`holdsPlayer`), and arms the start check again for that run.
  A player's clock first moves a moment after it is run, so the hold's own check, left to judge a run its join made in that check's last moments, would take the player for one that had stopped responding.
  A file whose track never loads is held until the watchdog's start check stops it as stalled (see [Media playback](media-playback.md#audio-playback-watchdog)).
  The following file's tap holds nothing while the file before it plays: it joins as its track loads, 0.011 to 0.101 s after it is made (median 0.015 s, 1,080 plays on GitHub's runner, run 49016912905).
  Should the file before end sooner, the service pauses the player, moves it on, and runs it once the tap has joined (`adoptFollowingFile()`), so none of the next file is heard at its own pitch.
- The hold is there because a mix that joins a running player can leave its tap out: Apple's AudioQueue.h sets up a processing tap only on a stopped queue ("paused is not sufficient"), so AVFoundation stops and starts the player's audio again for it.
  A mix that joined 0.2 to 0.5 s after a play left the tap out of the file's start, and at 0.2 s out of all of it in 3 of 11 plays, the file playing at its own pitch (B62's harness on the Mac's own output).
  A first pitch set just after a play did the same on GitHub's runner before its hold (B63): in 4 of 13 train runs of B63's guard a tap was prepared and never called, 3 of them its play with the pitch set at once (the mix joining 0.021 to 0.038 s after the play).
  In 3 of the 4 the player's clock stood still too, through the test's 3 s wait; in the other the file played on at its own pitch.
  A probe of that play on the runner, with the hold switched off, met it in 97 of 1,080 plays, each with the next file queued and its mix joining within 0.083 s of the play: 65 of 228 set at once, 32 of 114 set 0.02 or 0.04 s after, none of 738 set 0.06 to 0.30 s after.
  With no file queued it met it in none of 1,080, and with the hold in none of 1,080 (run 49016912905).
  A clock that stood still never moved in 2 more seconds, and ran on within 1.5 s of a pause and a play 0.05 s apart in 64 of 64, each tap prepared again and called by the probe's end, which points to the restart of the player's audio for a joining tap as what was lost.
- The unit is set up in prepare for the audio's format, and every buffer is allocated there and freed in unprepare.
  Process runs on AVFoundation's real-time audio thread and touches only raw memory: no allocation, no lock, no Swift object, no actor.
  A new pitch reaches the unit as a parameter, which an audio unit lets another thread change while it renders.
- A jump in the item's time empties the unit, so nothing from before it is heard after it: a call that starts before the last one did, or more than 50 ms of listening after it ended, at the faster of the two calls' speeds (`AudioPitchTapStretch.jumps(to:)`).
  A pause and a change of speed leave up to 30 ms between two calls that follow on (measured), where what the unit holds must be heard.
  The flags of a fetch are no guide: a live player marks neither a seek nor an end (measured), though an offline reader marks each jump.
- Audio the unit cannot be set up for passes through unchanged, and `AUDIO_PITCH_BYPASSED` is logged; so is a system with no unit.
  A failed render plays that slice at its own pitch and a failed fetch gives silence; both are counted, and `AUDIO_PITCH_FAULTS` is logged once, as the tap is finalized (see [Logs](logs.md)).
- A pitch tap is dropped with its item: `forgetPitchTaps(of:)` runs as a file named to follow is dropped (`dropFollowingFile`, which the reader reaches at each Play, skip, and chapter start of a multi-file book) and forgets the taps of items that are gone.
  The item's mix holds its tap while AVFoundation holds the item, and the tap's finalize frees the unit after both.
  Letting go of the player (a stop, a load, a failure, or the watchdog once a stuck player answers its pause) takes each tap out of its item's mix on the main actor (`takePitchTaps(outOf:)`): a player let go of went on rendering through its taps and never unprepared them.
- The reader keeps the pitch in `audioPitch`; `setAudioPitch(_:)` stores it in `Book.localPitch`, as a text book's voice pitch is, and the voice takes it only for [timed words](../reading-a-book.md#timed-words-in-place-of-the-recording), never for Where Am I? and other words.

## What the unit holds back
<!-- id: audio-pitch-latency; keys: 93 ms, 4096 frames, heardTime, placeToPlayOnFrom, endOnceHeard, AirPlay, AirPods, Bluetooth; status: incomplete; issues: FU47; src: TextMouth/Services/AudioPitchTap.swift, TextMouth/Services/AudioPlaybackService.swift -->

The unit gives each moment of sound later than it takes it, by the latency it reports: 4,096 frames at 44.1 and 48 kHz, 93 and 85 ms, and 512 at 8 kHz, 64 ms (measured).
A tap cannot fetch ahead to make up for that: one that asked for more than the call wanted, the most a call may take, got none, and the player's clock never started (measured).
The unit renders after the player's speed, so those are milliseconds of listening: at speed 2, 93 ms hold 186 ms of the recording.
Only an item with a tap has the delay, which is a book at a pitch other than 1.
Each start, by a play, a jump, a resume, or a change of speed, has that much more silence before it, and nothing of the recording is lost:

- What is heard runs `AudioPitchTap.delay` behind the player's clock, and `AudioPlaybackService.heardTime(atClock:)` is the one place that allows for it.
  So the place the service reports is the sound's: the saved place, Where Am I?, bookmarks, the chapter shown, the transcript following, a chapter mark, the sleep timer's fade and the lock screen's time all come from it.
  Only what concerns the player itself goes by its own clock: the end notice, the lead of the file queued next, and the watchdog.
- The place never falls behind the one recorded last, which a play or a seek sets to its target.
  The clock less the delay does at first, while nothing is heard, and a book opened and closed again and again would wander back by it.
- The player starts the tap's time at the target or before it, and gives the tap silence until it gets there, so nothing from before the target is heard again.
  A seek at 44.1 kHz starts it 35 ms before, on GitHub's Mac and over Bluetooth headphones on the development Mac alike; in the tests' 8 kHz files it started up to 0.14 s before there.
- Over those headphones the tap ran 0.23 to 0.25 s ahead of the clock, against 0.10 to 0.19 s on GitHub's Mac.
  So the clock seems to count a device's own delay, and the place to be the ear's there too, which only a recording could prove.

These were measured on GitHub's Mac by what was heard, at 44.1 kHz and speed 1 (`Scripts/agents/probes/player-tap/`).
The sound ran 87 to 94 ms behind the clock there.
At speeds 0.5, 2 and 3 it was up to 17 ms of listening off what the delay says, as the player's own change of speed is with no tap.

Not checked:
- whether the sound plays on after a pause on every device for as long as the player then leaves out, which only a recording can tell;
- a route change such as an AirPods switch (read as restarting the unit, which skips up to 93 ms and adds 93 ms of silence), and AirPlay (read as rendering on the Mac, so the tap runs);
- how much of the recording is left out as a first pitch is set while a file plays, where the player is held and run on.

### Where playing goes on, and how a file ends
<!-- id: audio-pitch-goes-on; keys: returnToHeardPlace, runningSpeed, adoptFollowingFile, forwardPlaybackEndTime, settleActionAtFileEnd, FU47; src: TextMouth/Services/AudioPlaybackService.swift -->

- A pause and a change of speed cut the sound off, and a player left where it stands goes on 0.2 to 0.3 s of the recording later.
  So both play on from the place heard (`placeToPlayOnFrom`): a pause sets the player back at once, and a change of speed seeks there.
  Both save that place in the same turn, once past a chapter's mark that was heard since the last tick (`returnToHeardPlace(_:)`).
  Until the player's clock has moved on from there, further changes of speed only set the rate, so a key pressed five times in a row adds its silence once.
- Changes of speed that come closely together can leave `AVPlayer` standing while it says that it plays, until a pause and a play (B386).
  On GitHub's Mac five changes 30 ms apart did so in 1 of 40 plays at the usual pitch and in 17 of 28 at a pitch of 1.5, and 90 ms apart in none of 80; skips and pauses 30 ms apart never did, in 400 plays.
  So the player takes the first change at once, and the newest of the later ones as soon as its clock runs at the speed it was given, 0.1 s after that at the earliest and 1 s at the latest (`isTakingSpeed`).
  A fixed wait of 0.1 s still left 1 of 60 standing; this way none stood still in 965 plays, with a key held down, a slider dragged and five changes in one turn.
  A speed chosen while a file's last moments are heard belongs to the next file: the delay goes by the speed the player runs at (`runningSpeed`).
- As it plays on after such a pause, the player left out 34 ms of the recording on GitHub's Mac, where the sound had played on for 44 ms after the pause, and about 3 ms over the headphones.
  So `resume()` doesn't seek once more: that left out nothing, and cost 0.05 s more of silence.
- At a change of speed it leaves out about one round of the output device: 80 to 90 ms of listening on GitHub's Mac, which asks for 3,779 frames at a time at 44.1 kHz, and 10 to 18 ms over Bluetooth headphones on the development Mac, which asks for 898.
  At speed 2 that is 174 ms of the recording there and 20 to 34 ms here.
  Stopping the player before the seek changed nothing, in six tries each way on both Macs, so the tests' limit goes by the device's round.
- At speed 2 and 44.1 kHz the tap's time puts the recording's first sound 21 ms after the place at a start on GitHub's Mac, and 33 ms after it at a change of speed over the headphones: it moves in steps of 23 ms of the recording there.
  By the marks in the probe's recording starts at that speed began 1 to 15 ms after their target, with a tap or without.
- The player comes to the end of a file or a clip before the sound does.
  It goes on calling the tap, with silence, which brings out what the unit holds, and the service acts on the end once the delay has passed (`endOnceHeard()`): it plays the next clip, moves the queue on, or finishes.
- A player that moves on into the next file by itself cuts off the last 75 ms of the one it leaves.
  With a tap it runs on past the end instead (`actionAtItemEnd` `.none`, `settleActionAtFileEnd()`), until the service moves it (`adoptFollowingFile()`).
  Should the end notice be lost, the clock finishes the file once it is past the end by the delay, and the progress check finishes a last file, whose clock stops.
  The silence between two files is 0.07 s longer for that, 0.36 s against 0.30.
- With a tap each clip of a chain ends in the player itself (`forwardPlaybackEndTime`), so what follows it in its file does not reach the tap.

## Between two files, and at a change of speed
<!-- id: audio-pitch-gaps; keys: FU50, noteTones, clockGapMs, speedBreakMs, next file, speed change; src: TextMouthProductionTests/AudioPitchPlaybackTests.swift, TextMouthProductionTests/AudioPitchTapTests.swift, TextMouth/Services/AudioPitchTap.swift -->

- The offline reader of `AudioPitchTapTests` checks three seconds of 440, 660 and 880 Hz tones in MP3 and M4B at 44.1 kHz.
  It measures each tone and counts the quiet frames at both ends together, first without a mix and then at pitch 1.5.
- On GitHub's Mac, `AudioPitchPlaybackTests` queues two copies of each recording at pitch 1, at 1.5, and at 1.5 with the second mix due to join 0.4 seconds late.
  The player is muted at volume zero before it starts.
  The Debug tap counts quiet frames in the input and output, then returns silence.
  The `FU50` log gives the time the mix joined, the first fetch, resets and quiet intervals of each tap.
  It subtracts the playing time from the elapsed time across the change of file and again when the test doubles the speed during the second file's middle tone.
  The time each buffer covers in the recording tells whether the tap saw both speeds.
  The test counts the longest break that ends at double speed separately, so an earlier pause cannot hide it.
- What it measured (run 52087074811, MP3 and M4B alike), before a file's last moments were played out and a change of speed sought the place heard (FU47):
  - From one file to the next, the clock waited 0.25 s at 1.5, and up to 0.02 s at pitch 1; on the development Mac it now waits 0.40 s at 1.5.
    With the mix 0.4 s late it waited 0.41 s, and 5 ms of the next file at most played at the file's own pitch, where the player now waits.
  - A change of speed left 0.11 s of quiet in what the tap gives, where the recording has 0.02 s.
    A seek while playing, as it makes now, has 0.32 s of silence before it (the probe).

## How it is tested
<!-- id: audio-pitch-tests; keys: AudioPitchTapTests, AudioPitchPlaybackTests, offline render, AVAssetReaderAudioMixOutput, runner-skips.conf, GitHub runner, silent files, iPhone unit tests; src: TextMouthProductionTests/AudioPitchTapTests.swift, TextMouthProductionTests/AudioPitchPlaybackTests.swift, Scripts/agents/runner-skips.conf, TextMouthProductionTests/BookGlobalDefaultsTests.swift, TextMouthProductionTests/ToneWriting.swift, TextMouthProductionTests/AudioPitchTapReading.swift, TextMouth/Services/AudioPitchTap.swift -->

- `AudioPitchTapTests` measure the pitch offline, through an `AVAssetReaderAudioMixOutput` with the player's own mix: a 440 Hz tone comes out at 880 Hz at 2, 220 at 0.5, 660 at 1.5, and 550 at 1.25, with its length kept and every frame rendered once.
  The files are at 44.1 kHz: mono and stereo WAVE, and the AAC `RecordingEncoder` writes.
  A seek and the short step back of a pause empty the unit once, and 30 ms left out do not.
  Clicks of 20 ms, the last ending 20 ms before the file does, come out later than without the tap by `AudioPitchTap.delay`, within 10 ms, at pitch 0.5, 0.8, 1.25 and 2 and speed 0.5, 1 and 2.
  They are read from a file and a silent one on one track, since a reader stops at the end of its audio with the last still in the unit.
  The iPhone's unit tests share the file, which may therefore name no audio framework.
  `ToneWriting` writes the WAVE tones and `AudioPitchTapReading.swift` reads them into memory with the asset reader (FU49).
  The iPhone may unprepare the tap only after a read has returned, so both tests that read the counts the unprepare publishes, the rendering's and the seek's, wait for it.
  They pass on GitHub, on the Mac and the iPhone.
- `testTheTapTellsAJumpInTheItemsTimeFromAudioThatFollowsOn` holds `AudioPitchTapStretch` to the steps a live player was seen to make: pauses, changes of speed, seeks, and a call whose time is not a number.
  `testTheTapMeasuresAForwardGapAtTheSpeedOfTheAudio` goes through 18 gaps at speeds up to 3.
- Eight `AudioPitchPlaybackTests` play silent files through the player and count what the tap's own callback did: a play through, a play held until the tap joins, the next file, a seek, a pause and a resume, speed 2, a pitch set while playing, and a player let go of as stuck.
  Two pin the player's clock, which a tap before the player's effects held: it moves after a play, and runs on once a tap set while playing has joined.
  Those of a seek, a pause and speed 2 play a tone that nobody can hear, at 8 and 44.1 kHz, muted and no louder than 16-bit audio's smallest step.
  A Debug count, `soundAfterJump`, tells it from the player's silence: the tap gets the recording from the place of the sound on, and nothing before it (`assertTheRecordingGoesOn`).
  Three pin the place reported against that clock: it runs the delay behind it at speed 1 and 2, never falls behind a play's or a seek's target, and doesn't wander back in ten short plays.
  Two pin the ends: a file's play and each clip end only once the last of them has been heard, and the queue moves on no earlier, a pause in a file's last moments and a seek past its end too.
  A test of `PlaybackWatchdogTests` loses the notices of two files' ends, and each file still finishes once.
- Others do what a listener may do at an awkward moment: press the speed's key as a file ends or five times in a row, move the place while paused, pause right after a chapter's mark, or lose the headphones.
  They run on GitHub too; none can catch a wrong pitch.
- `testTheLastToneComesOutWholeAndNothingFromBeyondAClip` runs on GitHub alone, muted, with the Debug tap's counts: the tone a file or a clip ends with comes out of the tap whole, and a loud one right behind the clip never goes in.
- `PlaybackUITests.testAnAudiobookAtAPitchPlaysFromTrackToTrackToItsEnd` presses Play on GitHub's iPhone simulator, where the unit tests may play nothing.
- Taps let go with their items: `testAFileTakenOffTheQueueBeforeItsTapJoinsLetsGoOfTheTap`, `testAFileTakenOffTheQueueAfterItsTapJoinedLetsGoOfTheTap`, `testAStopLetsGoOfTheTaps`, and `testAPlayerLetGoOfAsStuckEndsItsTapsRendering`.
  The half where items go after the queue moves on has no test, nor has the `AUDIO_PITCH_FAULTS` line being written (`testAnyOneFaultCountIsAFaultForTheLog` pins the decision and the words).

### The tests of the hold
<!-- id: audio-pitch-hold-tests; keys: B63, holdsPlayer, start check; src: TextMouthProductionTests/AudioPitchPlaybackTests.swift -->

- Two guard B63's case.
  `testAFirstPitchSetWhileAFilePlaysHoldsThePlayerUntilItsTapJoins` has the tap join half a second late, and sees the player at rate 0 from the set to the join, then running, with the tap called.
  `testAPitchFirstSetJustAfterAPlayReachesTheFile` plays 29 times, each with the next file queued: it sets a first pitch at once and every 10 ms from 0.08 to 0.28 s after a play, then aims seven mixes at joins every 10 ms from 0.19 to 0.25 s, by the plays' own time from a set to its join.
  Each failure gives its set time, when the mix joined, and whether the tap went uncalled or the clock stalled, and the log gets when each mix joined.
  With the hold switched off the first failed 30 of 30 on GitHub; with it, both passed 30 of 30, the guard's 870 plays with none failed (run 49016912905).
  The test of a pitch set while playing sets it only once the player's clock moves, past that window.
- Four pin the hold's ways out.
  `testAPlayerHeldForATapThatNeverJoinsIsStoppedAsStalled`: the pitch is set once the play's own start check has passed, and its tap joins after the test, so only the hold's start check can stop the player, as stalled: the watchdog's later checks never judge a player at rate 0.
  `testTheJoinThatRunsAHeldPlayerArmsTheStartCheckAgain`: the watchdog reads a clock standing still from the set until past the hold's check, and the tap joins half way to it, so only the run's own check, armed at the join, may judge the run.
  `testAPauseWhileTheTapIsJoiningHoldsThroughTheJoin`: a pause while held keeps the player paused through the join, and a pause and a resume while held leave it to the join.
  `testASpeedChangeAndASeekWhileTheTapIsJoiningWaitForTheJoin`: the join runs the player at the speed, and from the place, set while it was held.
  With the hold's own check switched off the first failed 5 of 5 on GitHub, and with the join's switched off the second failed 5 of 5, the hold's check stopping the player as stopped responding; as committed, all four passed 5 of 5 (run 49047071513).
- Should the player stop calling a tap, its time stops, the stall check stops playback after about 8 to 10 seconds, and the alert says "Playback stopped: the audio stopped responding.
  Press Play to try again; if it stops again, quit and reopen TextMouth."
  The watchdog is in [Media playback](media-playback.md#audio-playback-watchdog).
