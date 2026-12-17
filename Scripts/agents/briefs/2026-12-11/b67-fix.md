# b67fix (Opus): why gate B1 failed B67's pitch-tap test, fixed at its cause

Slug: `b67fix`. Issue: B67 (both apps). You take over `fix/b67-file-end-stop` at `5d004e5fa` from b67train, which has stopped.
**Your branch:** in your own worktree, `git switch fix/b67-file-end-stop`. No other agent works on it now.

## Why

Gate B1 (train 1213-1011, run 49126173990) merged B67 at `5d004e5fa` with five other branches onto main `8f4352766`. Its Mac suite ran 16704 tests with one failure, a test B67 changed, which failed all three tries (each about 5.03 s):
- `AudioPitchPlaybackTests.testAFileNamedAgainLetsGoOfTheTapOfTheItemItTookOff`, line 599, `eventually { report.counts.isFinalized }`. Every count was zero: "prepares 0 … finalized false".
- The log is `build/orchestrator/train/trains/1213-1011/run.log` in the main checkout, lines 21785 to 21834.
- The test passed in 1213-0654 (B67's last train, 12 classes) and in every train before B67 changed it.

B67 left the gate, and the other five branches are being tested again without it (gate B1b). B67 goes into the next gate once this is fixed.

**The orchestrator's reading, not proven:**
- B67 put `eventually { playback.duration > 0 }` between two steps: the file named to follow is queued (`queuePendingFollowingFile()`, in the duration task), and then the test takes it off (it names 14.wav).
- That wait spins the main run loop, so the task in `attachPitchTapIfShifted(to:)` can finish `loadTracks` and set the item's audio mix before the drop.
- Before B67, the drop came in the same main-actor turn as the queueing, before any mix existed. The tap's only holder was `pitchTaps`, and `forgetPitchTaps(of:)` let it go at once.
- Once a mix is set, the tap lives as long as its item. In the gate's run, something held the item or its mix past the 5-second wait.
- Each try logged three `FigFilePlayer` lines, which suggests 13.wav was queued.
- What held it could be `AVQueuePlayer` after `remove(_:)`, an autorelease pool drained only when the test ends, or the service itself.

## Your task

1. **Find what holds it, with evidence from GitHub.** Make both orders deterministic, each in its own test:
   - the item is taken off before its mix is set;
   - the item is taken off after its mix is set (wait for the tap's mix, for example with a test hook on the entry's `awaitsMix`).

   Find out whether and when the second order's tap finalizes, and what releases it.
2. **Fix it at its cause.**
   - The app may keep a removed item's tap and its time-pitch unit, at each Play in a chapter of a multi-file audiobook or at each change of the file named to follow. If so, that is a leak in the product.
     - Fix the product, for example by clearing the mix of an item taken off the queue, as `takePitchTaps(outOf:)` does for a released player.
     - FR81 measured that a cleared mix unprepared its tap about 50 ms later, and the tap was then finalized.
     - The test stays strict.
   - If only the test holds it, fix the test, and say how that was proven.
   - Under the user's rules: no longer wait, no retry, no skip, and no fallback that hides it.
3. **Train.**
   - From the main checkout: `python3 -I -B Scripts/agents/build-train.py request --agent b67fix --branch fix/b67-file-end-stop --areas audio --classes AudioPitchPlaybackTests,<every other class you touch> --note "B67: the pitch tap of a file taken off the queue"`.
   - The queue is held for gate B1b until that train leaves (about 13:25). Your request waits in `held/` and rides the train after it, with a result about 16:00.
   - Wait in the background with `python3 -I -B Scripts/agents/wait-for-result.py --agent b67fix --timeout 300`, from the main checkout.
   - No hand-sent runs today. GitHub runs five macOS jobs at once, and a hand-sent run slows the gates.

## Rules for this branch

- **No sound from this Mac.** Tests that play through a real player run only on GitHub; never run one here.
- `docs/architecture/state/media-playback.md` is near the 40,000-byte limit. An addition there needs a split first (`doclib`, `docs/agents/writing-docs.md`).
- Tonight, `make check` runs on this Mac for the release, from 23:00. Your type-checks then wait for the heavy lock.
- Every `rm` takes a literal or relative path.
- Never push, except through the train tools. Never merge into main.
- Today the user asked for checks and merges, and no new features. Keep the change to this failure.

## Checks

- `make typecheck-tests`, `make typecheck-ios-tests` and `make typecheck-ios`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the tools tests.

## Read first

- `AGENTS.md`.
- `build/orchestrator/dec11/b67train-report.md` and `build/orchestrator/dec11/b67-report.md`.
- `Issues/B67.md`.
- In `TextMouth/Services/AudioPlaybackService.swift`: `queueFollowingFile`, `dropFollowingFile`, `attachPitchTapIfShifted`, `forgetPitchTaps` and `takePitchTaps(outOf:)`. Also `TextMouth/Services/AudioPitchTap.swift`.

## Report

At most 25 lines:
- READY or not, at a named tip;
- what held the tap, and the evidence;
- the fix and its commits;
- the train's exact Executed lines;
- anything left, with any decision of yours marked as yours.
