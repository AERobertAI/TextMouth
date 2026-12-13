# b67train (Opus): take B67's train, send its probe when GitHub is free, and set the guard's margin from the measurement

Slug: `b67train`. Issue: B67 (both apps). You take over `fix/b67-file-end-stop` at `a0edab5b4` from b67, the Fable hunter, which has stopped.
**Your branch:** work in your own worktree: `git switch fix/b67-file-end-stop`. No other agent works on it now.

## Why

b67 (Fable) narrowed B67: an audiobook's next file, queued 7 ms before the playing file's end, was adopted and then lost inside AVFoundation, and the player stopped. Apple promises nothing for an insert that straddles an item's end. b67's fix (`15ecb3df4`, `AudioFollowingFilePolicy`) queues no file named with under 0.1 s left; the next chapter's own load plays it on a new player. A test that fails on the old code goes with it.
- **The 0.1 s is b67's guess.** The loss was at 7 ms, and no play from 15 to 60 ms lost its file. Under the user's rule a limit comes from a measurement, so the margin is yours to measure.
- Read `build/orchestrator/dec11/b67-report.md` first: the cause, the risks, and the probe.
- The user's rule (November 28): Fable builds; a fresh agent waits on GitHub and fixes. That is you. A subtle audio cause is why you are on Opus.

## Your task, in this order

1. **The train.** b67's request (at `a0edab5b`, area `audio` plus eight playback classes) is in the queue for the train after the merge gate. Wait in the background with `python3 -I Scripts/agents/wait-for-result.py --agent b67 --timeout 240`, run from the main checkout. Fix any failure in B67's classes, with its cause stated; b67's report names two risks.
2. **The probe.** `scratch/b67-probe` (`2d030023f`) holds `B67LateQueueProbeTests.swift` and a switch that turns the guard off. It stays off every other branch.
   - First type-check it so the new file is surely compiled.
   - Send it by hand with `github_run.py` (see `docs/developer/testing-github.md`, "Probes") **only when no train holds GitHub's test branch**: `build-train.py status` shows no train running, and the queue is empty. Post on the board before you send (TL63: a hand-sent run holds the trains back). At most two hand-sent runs.
   - If no such gap comes before about 08:00, say so; the probe waits for the morning.
3. **Read the probe.** One "B67LATE … END" line per play, at leads of 0 to 12 ms. O is the old code, R a bare `AVQueuePlayer`, P is R plus the `.pause` after the move, F the fix.
   - A loss in R (`ranOn=0`) is AVFoundation's alone. A loss in P and O but never in R blames the `.pause` step, which TextMouth can fix at its cause. F must always show `ranOn=1`.
   - Then set the guard's margin from the largest lead that lost a file, with room for ordinary run-to-run noise, and say the figures in a code comment and your report. If the cause is the `.pause` step, fix that instead, and say whether the guard is still needed.
4. **After B63 is in main** (the board says when): merge main into your branch with `--no-ff`, type-check, and request one more train over B67's classes and the audio area. That train is the evidence for READY.

## Rules for this branch

- **No sound from this Mac.** Tests that play through a real player run only on GitHub; never run one here.
- Under the user's rules: no retry, no longer wait, no skip, and no fallback that hides the loss.
- `docs/architecture/state/media-playback.md` is at 39,916 of 40,000 bytes: an addition needs a split of the page first (`doclib`, `docs/agents/writing-docs.md`).
- Tonight `make check` runs on this Mac for the release (from 02:00 at the latest); your type-checks wait for the heavy lock meanwhile. If a type-check says the disk is short, tell the orchestrator on the board; don't delete what isn't yours.
- Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-tests`, `make typecheck-ios-tests` and `make typecheck-ios`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `build/orchestrator/dec11/b67-report.md`, the handoff.
- `Scripts/agents/briefs/2026-12-11/b67.md` and `b63-hunt.md`.
- `Issues/B67.md` and `Issues/B63.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- the probe's figures by variant and lead, and what they prove;
- the margin you set, and why;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
