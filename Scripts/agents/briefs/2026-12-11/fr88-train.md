# fr88train (Sonnet): take FR88's train, fix what fails

Slug: `fr88train`. Issues: FR88 and FU08 (iPhone). You take over `feature/fr88-iphone-listening-flow-check` at `2ec6da920` from fr88rev, the Fable reviewer, which has stopped.
**Your branch:** work in your own worktree: `git switch feature/fr88-iphone-listening-flow-check`. No other agent works on it now.

## Why

fr88 (Fable) built the iPhone's listening flow: a book opened from the Reading List is read from the list, the Reading List's options, Previous and Next in Folder and in Reading List in the reader, and the Keep switch in Settings, Sync. fr88rev (Fable) reviewed it, fixed two medium and two low findings with tests, moved FR88's interface test out of the file DR27 also changes, and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr88rev-report.md`, from "Train request" to its end. It names the tests most likely to fail.
2. **Check the request's classes.** fr88rev's request (agent `fr88rev`, at `2ec6da92`, areas `reading-list,playback-end,sync,phone`, 23 classes, `--ios-size`) is held in `build/orchestrator/train/held/1797130141304-fr88rev.json` until the B63 and FMT55 merge gate leaves (board #8453), then goes back to the queue for the train after.
   - Its classes must include the iPhone interface classes FR88 changes: `ListeningFlowUITests` (new), `ReaderUITests`, `SyncSettingsUITests` and the options sheet's audit, as well as `PhoneListeningFlowTests`. fr88's own first request named none, so they have never run.
   - If any is missing, request again as yourself with them (below); your newer request replaces nothing of fr88rev's, so withdraw fr88rev's held file only by asking the orchestrator on the board.
3. **The result** is written to `build/orchestrator/train/results/fr88rev.md` (or `fr88train.md` for your own request) and posted on the board. Wait with a background loop on the file, not by polling in the foreground. The train loop may pause between about 00:10 and the orchestrator's relaunch; that's expected.
4. **Fix every failure** in FR88's, FU08's or fr88rev's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it in your report.
   - After each fix: the three type-checks clean, then `python3 -I Scripts/agents/build-train.py request --agent fr88train --branch feature/fr88-iphone-listening-flow-check --areas reading-list,playback-end,sync,phone --classes <the failed classes and their neighbours> --ios-size --note "FR88 train fix"`.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass.
   - The waits fr88rev kept or turned into state checks are named in its report; a timing failure is fixed by waiting on the reader's state, never by a longer sleep.
5. **After B63, FMT55 and DR01 merge into main** (tonight, after the release's `make check`; the board says when): merge main into your branch with `--no-ff`, resolve, type-check, and request one more train over all of FR88's and FU08's classes. That train is the evidence for READY.
   - By fr88rev's trial merges the only conflict is `project.pbxproj` (the train regenerates it). If DR27 or FR53 F2/F3 merge first, keep both sides' lines.

## Rules for this branch

- Tonight `make check` runs on this Mac for the release (from about 23:00 or 02:00). Your type-checks then wait for the heavy lock; keep reading and writing meanwhile. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start.
- If a type-check says the disk is short, tell the orchestrator on the board; don't delete what isn't yours.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on.
- Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `build/orchestrator/dec11/fr88rev-report.md`, the handoff.
- `Scripts/agents/briefs/2026-12-11/fr88.md` and `fr88-review.md`.
- `Issues/FR88.md` and `Issues/FU08.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps (fr88rev's lines, corrected if needed);
- anything left, with any decision of yours marked as yours.
