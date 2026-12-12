# b63hunt (Opus): find why B63's guard failed twice on GitHub, and fix the cause

Slug: `b63hunt`. Issue: B63 (reopened December 12, assigned to you).
**Your branch:** `git switch -c fix/b63-github-stall 633551eeb` (main after this morning's merges).

## What happened

Train 1212-0726 (run 48974061617) ran the whole Mac suite, 16,374 tests, on main plus seven branches merged together.
`AudioPitchPlaybackTests.testAPitchFirstSetJustAfterAPlayReachesTheFile`, B63's guard, failed on tries 1 and 2 and passed on try 3:
- try 1: "B63: pitch set 0.003 s after the play (meant for 0.00 s), its mix joined at 0.038 s: the tap was prepared but never called, and the player's clock stalled: it moved 0.000 s after the tap's prepare, in a wait of 3 s; prepares 1, unprepares 1, bypassed 0; 8000.0 Hz, 1 channels, 4096 frames at most, latency 512; rendered 0 calls, 0 frames, passed through 0; resets 0, latest to none, furthest 0.000 s; failed fetches 0, failed renders 0, short pulls 0, unpulled 0; finalized false";
- try 2: the same for the play meant at 0.13 s (set at 0.131 s, mix joined at 0.322 s), after earlier plays of that try went well.

The train's log is `<main checkout>/build/orchestrator/train/trains/1212-0726/run.log` (the test's lines start at 18522; system lines such as "FigPlayerModerator signalled err=-17511" sit beside the failures).

What is known:
- The guard passed on its first try in the seven trains that ran it since 1210-1441, the whole suite of 1212-0108 among them, and in make check on this Mac (29 plays, December 11).
- B63's own measurements: 0 of 154 plays on GitHub left a tap uncalled (December 10); B62's harness saw 3 of 11 on this Mac's real output.
- None of the seven branches changes `AudioPitchTap.swift`, `AudioPlaybackService` or the player. fu49b changed only the test helper (`renderingHasEnded`); flakes made two speech render tests of `AudioEngineBehaviorTests` run on GitHub (they skip themselves), and added a scripted refusal test to `SpeechWriteTraceTests`.
- Here the clock itself stood still (moved 0.000 s), with the tap prepared and never called: a whole player stalled, not only a late tap.

## Your task

1. **Reproduce it on GitHub.** Many runs, never retries: `test_iterations` on the guard alone, then on `AudioPitchPlaybackTests`, then on the audio area, then in the suite's order up to the guard (see [Tests on GitHub Actions](docs/developer/testing-github.md), "Probes"). Say how often each fails.
2. **Find the cause.** Read the code under test (`AudioPitchTap`, the player's tap and mix, `setPitch`, `runAtPlaybackSpeed()`), not only the test. Possible causes to rule in or out:
   - B63's race itself: a tap made while a file plays, joining a running player;
   - the runner's audio (no real device): what stalls a player's clock there, and whether a test before the guard leaves a player, an engine or a session running;
   - the guard's own steps (its waits, its new service per play).
3. **Fix the cause** with a test that fails without the fix, in the app if the app is at fault, and prove it with many runs on GitHub. No retry, no longer wait, no skip, and no fallback that hides the stall (the user's rules). If the runner alone is at fault, prove it and say what to change in the runs.
4. If it is B63's race in the app, the fix covers both apps (the code is shared); say what the iPhone has.
5. **Docs:** `docs/architecture/media-playback-audio-pitch.md` (the race, the cause, the fix), and B63's guard in the testing pages.

Comment on B63 as `b63hunt` with each measurement as you make it.

## Rules for this hunt

- **No sound from this Mac:** the guard plays through a real player, so it runs only on GitHub. Never run it, or any test that plays, on this Mac.
- **GitHub's test branch is shared:** send at most four hand-sent runs, one at a time, each only while no train holds the branch (`build-train.py status`), and post on the board before each (TL63: a hand-sent run holds the trains back).
- A probe commit that breaks something on purpose stays off every branch.

## Verification

`make typecheck-tests REF=<tip>`, `make typecheck-ios-tests` if a shared file changes; `make lint-tests`, `make lint-docs`, the tools tests; one train with the audio area and your classes (`--areas audio`).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work at a normal pace); `issuelib show B63 B62`; `docs/architecture/media-playback-audio-pitch.md`; `docs/developer/testing-github.md`, "What differs from this Mac" and "Probes".

## Report

At most 40 lines: first line, the cause in one sentence, and whether you changed code (which files); each measurement with its run id and counts; the fix and its proof; each train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
