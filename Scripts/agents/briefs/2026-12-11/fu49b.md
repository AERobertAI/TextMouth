# FU49 with question 105's answer b, and TL60 and TL61: the iPhone no-sound check by allowed names (Opus)

Slug: `fu49b`. Issues: FU49, TL60, TL61 (`issuelib show` each).
Branch: make `tests/fu49-allowance` from **tests/fu49-ios-pitch-tests-check** at 9f613940d (`git switch -c tests/fu49-allowance 9f613940d`), then merge main (d14852d27) into it with `--no-ff`.

## Where things stand

- FU49: FR81's offline pitch tests (`AudioPitchTapTests`) did not run in the iPhone bundle. fu49 built it and fu49check checked it on `tests/fu49-ios-pitch-tests-check` (train 1210-0849 passed: Mac 1,016 tests, iPhone 8 of 8).
- That branch reads the test's sound file with a Debug-only reader inside the app (`AudioPitchTap.samples(readingFileAt:)`), since the iPhone no-sound check (`Scripts/agents/ios_ui_tests.py`) refuses any iPhone test file naming Apple's audio frameworks.
- Question 105 (`humanQuestions/2026-12-06.md`, unanswered) offered a (that, built), b, and c (Mac only), and recommended b: "The reader stays in the tests. The safety check lets that one test file use only the 12 reading names it needs, and anything that plays, records or speaks still fails. This works like the check's existing allowance for two speech-writing test files, under your November 28-29 rule that decoding audio into memory without playing it is fine. About 160 lines change, and the app loses the 100." The orchestrator's rule: build the recommended answer while a question waits.
- The user's rule (November 28-29): "writing audio to memory is fine"; playing sound aloud or opening a microphone in a test stays forbidden.

## Items (one commit each, with tests in `Scripts/agents/tests`)

1. **TL60: an allowance names what its file may use.** Each allowance in the no-sound check lists the names its file may use, and every other audio name is refused in it. Move the two speech-writing files' allowance to such a list, built from what they use today. Add `MusicDevice` to the framework pattern, and make sure the 7 names TL60 lists are refused in every file. A test for each.
2. **TL61: one reader of the iPhone test list.** The check and `typecheck.py` read `project.yml`'s `TextMouthiOSTests` sources with one shared reader that understands every entry form (`- X.swift`, `- path:`, a listed folder), or fails on one it can't read, with a test.
3. **FU49 by answer b.** The test-only reader moves into the iPhone test files, under an allowance listing only the reading names it needs (about 12); the Debug-only reader leaves the app. The pitch tests stay as fu49check left them (the seek test waits for the rendering's end).
4. **Prove it:** the check refuses a test that plays (`AVAudioPlayer`, `AVAudioEngine.start`, `AudioQueueStart`) or records in the allowed file; the tools tests pass; the iPhone runs the pitch tests on a train.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you); `Scripts/agents/ios_ui_tests.py` and its tests; `Scripts/typecheck.py` or wherever `typecheck.py` lives (`git ls-files | grep typecheck`); FU49's two briefs in `Scripts/agents/briefs/2026-12-10/` (`fu49.md`, `fu49-check.md`) for the history.

## Neighbours

`fmt63d4` and `fu40` add files to `project.yml`'s iPhone test list; keep your change to the list's reader, and merge main before your last train.

## Stop

Run the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`), `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, `make lint-tests`, and `Scripts/check-selftest.sh` if a script it covers changed; request one last train with `--classes AudioPitchTapTests,AudioPitchPlaybackTests --areas audio,phone`; wait with one background `wait-for-result.py`, fix, and repeat until it passes. Report as the shared brief says, at most 50 lines: the names each allowance lists, the size change of the iPhone app, and the train's iPhone line.
