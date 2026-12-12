# b63check (Opus): check and fix B63's fix, the player held until the first pitch's effect joins

Slug: `b63check`. Issue: B63 (in progress).
**Your branch:** `git switch -c fix/b63-github-stall-check c5270f15f` (b63hunt's tip of `fix/b63-github-stall`, with main feb2567da merged).
Merge main into your branch with `--no-ff` before your train. B63 merges after 0.6.8, which goes out tonight without it.

## Why

b63hunt found the cause of B63, and its report is `build/orchestrator/dec11/b63hunt-report.md` in the main checkout. Read it first.
- **The cause.** An audiobook's pitch could first be set within about 0.05 s of Play while the next file was queued. The playing file's pitch effect (its tap) then joined the player as its audio was starting, and the restart a joining tap needs was lost. The tap was never called, and the clock stood still or ran on at the file's own pitch.
- **Why it matters.** A book with a saved pitch applies it as Play starts, so the race can reach anyone who uses the Audio pitch slider (FR81, 0.6.7), not only GitHub's runner.
- **The fix** (20f07a702, in `AudioPlaybackService.swift`, which both apps share). Setting a first pitch while a file plays holds the player at rate 0 until the tap joins, with the watchdog's start check armed. Any play, resume or speed change asked for meanwhile waits for every playing item's tap.
- **The proof.** On GitHub: 97 of 1,080 plays failed without the hold, and 0 of 1,080 with it. The new test failed 30 of 30 with the hold off.

Playback is the app's heart. The user is blind, and speech is how they know where they are. So a hold that never lets go is worse than the bug it fixes: the B48 freeze (December 3) began with engine calls on the main thread.

## Your task

1. **Review the hold as a checker**, and fix what you find on your branch. Check every way out of the hold:
   - the tap joins;
   - the tap never joins, or joins late;
   - the item fails, or is removed;
   - pause, stop, seek, a speed change, or the next file arriving while held;
   - the book closes, or another book opens;
   - on the iPhone, the app going to the background or an interruption;
   - a route change, such as AirPods leaving.
   The player must never stay at rate 0 without the watchdog acting and the person hearing why. Check thread and actor use, and that nothing new blocks the main thread.
2. **Lean code.** Report duplication and slow paths, with sizes.
3. **b63hunt's open question.** An audiobook that moves on by itself into its next file before that file's tap is ready plays at the file's own pitch until the tap joins. Measure how often, from the runs you have or one hand-sent run. Say whether the hold should cover it, and how many lines that would take. Build it only if it is small and clearly right, and say so either way.
4. **Tests.** Every fix gets a test that fails without it. Keep b63hunt's two guard tests.
   - No test plays sound on this Mac: the hosted suite never runs here.
   - Probes and hand-sent runs go on GitHub only. Hand-sent runs on TestBuild wait for the train (see `docs/developer/testing-github.md`).
   - At most 3 hand-sent runs.
5. **Docs:** the pitch page (`docs/architecture/state/media-playback-audio-pitch.md`), with each fix. Run `doclib affected`.

## Checks and train

- `make typecheck-tests` and `make typecheck-ios-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the tools tests.
- **b63hunt's train.** Its request, at 41b3aca39, rides the train after FU54's merge gate, starting about 18:45 (my estimate). Its result goes to `build/orchestrator/train/results/b63hunt.md`. Read it as your baseline.
- **Your train:** `python3 -I Scripts/agents/build-train.py request --agent b63check --branch fix/b63-github-stall-check --areas audio,phone --classes AudioPitchPlaybackTests,AudioPitchTapTests,<your classes> --ios-size --note "B63 check"`. Check `Scripts/test/areas.conf` for the area names.
  Wait for it with `Scripts/agents/wait_train.py`, fix what fails, and report with its exact Executed lines for the Mac and the iPhone.
- Tonight from about 22:45, `make check` runs on this Mac for the release. Your type-checks then wait for the Mac's heavy-work lock.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Issues/B63.md`.
- b63hunt's report.
- `docs/architecture/state/media-playback-audio-pitch.md`.
- The B48 notes in `docs/architecture` (the audio engine and the main thread).

## Report

At most 30 lines:
- READY or not, at a named tip;
- each finding, with its severity, its fix commit, and the test that proves it;
- the answer to b63hunt's question;
- the trains' exact Executed lines;
- the checks' results;
- anything left, with any decision of yours marked as yours.
