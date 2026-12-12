# fu49bcheck (Opus): check and fix FU49 b, TL60 and TL61 before their merge

Slug: `fu49bcheck`. Issues: FU49, TL60, TL61 (assigned to `fu49b`; comment only as `fu49bcheck` if you must).

**The branch you check:** `tests/fu49-allowance`, tip **80ebd7880**, by fu49b, on main d2e73dc7f.
**Your branch:** `tests/fu49-allowance-check`, made at the tip: `git switch -c tests/fu49-allowance-check 80ebd7880`.

## History

- fu49 moved FR81's offline pitch tests into the iPhone's unit bundle, reading the test's sound file through a Debug-only reader inside the app; fu49check checked that (`Scripts/agents/briefs/2026-12-10/fu49.md`, `fu49-check.md`; train 1210-0849 passed). Their commits run up to 9f613940d and are not on main either: you check the whole branch, but they were checked once.
- Question 105 asked where the test-only reader belongs; its recommended answer b was built tonight by fu49b (`Scripts/agents/briefs/2026-12-11/fu49b.md`): the reader lives in the tests, and the iPhone no-sound check lets that one file use only the names that read audio into memory.
- The user's rule (November 28-29): writing or decoding audio into memory is fine; playing sound aloud or opening a microphone in a test is not.

## What fu49b says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/fu49b-report.md`.
- **TL60** (`4fd525ef0`): each allowance in `Scripts/agents/ios_ui_tests.py` lists the audio names its files may use; anything that plays, records or speaks fails every file, listed or not; `MusicDevice` joins the framework names; the speech writers' list has 7 names. Its own additions, not the user's rule: AudioServicesPlayAlertSound, AudioDeviceStart, AUGraphStart and every AVCapture type fail every file.
- **TL61** (`a5648de52`, `75b93d6dc`): `Scripts/agents/project_sources.py` reads a target's sources in `project.yml` (`- X.swift`, `- path:`, listed folders) and stops with the line number on any form it can't read faithfully; the no-sound check and `Scripts/ios/typecheck.py` use it; it reads the real `project.yml` exactly as the old pattern did.
- **FU49 b** (`73ee876ba`, `a3dc8a0b2`): the reader is `TextMouthProductionTests/AudioPitchTapReading.swift`, listed for `TextMouthiOSTests` under a reading allowance of 13 names; `TextMouth/Services/AudioPitchTap.swift` is main's again; the reader opens only `.wav` and `.m4a`, so Ogg is refused before anything opens.
- **Proof** (`2deb5ab03`): 12 ways to play, record or speak, added to the real reader, each fail the check; 10 break-proofs caught.
- **Gates:** tools tests 1488 OK; both test type-checks clean; `make lint-tests` exit 0 with 16 findings it says come from the reader leaving the test file.
- **Train 1211-2340** (shared with b61's branch): its own classes passed on both apps (Mac 23 of 23, iPhone AudioPitchTapTests 10 of 10); the train failed on b61's `ZIP64SizeTests` and on `LargeTextUITests.testTheSleepTimerSwitchLabelIsNeverShorterThanItsWords` (filed as Q62, given to the `flakes` agent: not yours).

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at:
   - **ways past the check:** a play, record or speak call the patterns miss (an alias such as `typealias P = AVAudioPlayer`, `NSClassFromString`, `import AVFAudio`, `AudioOutputUnitStart`, `AudioUnitInitialize`, `AVAudioPlayerNode`, `AVQueuePlayer`, `AVPlayerItem`, `SystemSoundID`); a name allowed in one file used from another; a comment or string that hides or falsely trips a name;
   - **`project_sources.py`:** does it refuse what it can't read, and read every form the real `project.yml` uses, for every target the two tools ask for? Does any caller still read `project.yml` by its own pattern?
   - **the reading allowance:** are its 13 names reading only? Does the reader decode into memory and never reach an output device?
   - **the 16 `lint-tests` findings:** does a pitch test still assert what it did before, or did its checks move into a reader that throws where the test should fail?
   - **lean code:** duplication and slow algorithms, with their size in lines.
2. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
3. **The docs** fu49b listed as needed: `docs/developer/testing-iphone.md`, `docs/developer/building-ios.md` and `building.md` (both tools read the list through `project_sources.py`), and `docs/agents/orchestrator.md`'s helper scripts (`project_sources.py`). Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says.

## Verification

1. The tools tests: `python3 -I -B -m unittest discover -s Scripts/agents/tests`.
2. If Swift changed: `make typecheck-tests REF=<tip>` and `make typecheck-ios-tests`.
3. `make lint-tests` and `make lint-docs`.
4. One train: `--classes AudioPitchTapTests,AudioPitchPlaybackTests --areas audio,phone`, plus the classes of anything you change; wait with one background `wait-for-result.py`, fix, and repeat until your classes pass on both apps. A failure in another branch's class sharing your train is not yours: name it and go on.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show FU49 TL60 TL61`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; the tools tests' count; the train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
