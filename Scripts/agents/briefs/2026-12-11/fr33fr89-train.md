# fr33fr89train (Sonnet): take FR33 and FR89's train, fix what fails, and finish the docs

Slug: `fr33fr89train`. Issues: FR33 and FR89 (iPhone). You take over `feature/fr33-fr89-iphone-reread-check` at `cc02a160e` from fr33fr89rev, the Fable reviewer, which has stopped.
**Your branch:** work in your own worktree: `git switch feature/fr33-fr89-iphone-reread-check`. No other agent works on it now.

## Why

fr33fr89 (Fable) built FR33 and FR89: Book Info on the iPhone has Text Encoding, Braille Code and Braille File Characters, as on the Mac. fr33fr89rev (Fable) reviewed it, fixed one high finding (a re-read stopped half-way left new text beside the old record; `RereadJournal` now puts the book back) and two low ones, and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr33fr89rev-report.md`, items 9 to 19. It names the tests most likely to fail and what else to watch.
2. **The train.** fr33fr89rev's request (agent `fr33fr89rev`, at `cc02a160`, 231 classes, `--ios-size`) is held in `build/orchestrator/train/held/` until the B63 and FMT55 merge gate leaves (board #8453), then goes back to the queue for the train after. Its result is written to `build/orchestrator/train/results/fr33fr89rev.md` and posted on the board.
   - Wait with a background loop on that file, not by polling in the foreground.
   - The train loop may pause between about 00:10 and the orchestrator's relaunch; that's expected.
3. **Fix every failure** the train finds in FR33's, FR89's or fr33fr89rev's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it in your report.
   - After each fix: the three type-checks clean, then request a train as yourself: `python3 -I Scripts/agents/build-train.py request --agent fr33fr89train --branch feature/fr33-fr89-iphone-reread-check --areas braille,reader-text,phone,sheets,web --classes <the failed classes and their neighbours> --ios-size --note "FR33 and FR89 train fix"`. Withdraw nothing of fr33fr89rev's; a newer request of yours supersedes.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass.
4. **While you wait, the docs fr33fr89rev listed (item 15):**
   - the MachineLocalPaths section of `docs/architecture/shared-helpers.md` (the Reread Journals folder);
   - `docs/user/this-macs-folders.md` (the "Reread Journals" folder);
   - `docs/architecture/launch.md` (the new first step, `settleStoppedRereads`);
   - `docs/architecture/state/package-records-places-and-files.md`;
   - `docs/developer/testing-iphone.md`: the interface bundle has 74 tests, not 37 (count them again on your tip).
   Use `doclib show` and `doclib affected`; follow `docs/agents/writing-docs.md`.
5. **After B63, FMT55 and DR01 merge into main** (tonight, after the release's `make check`; the board says when): merge main into your branch with `--no-ff`, resolve, type-check, and request one more train over all of FR33's and FR89's classes. That train is the evidence for READY.
   - Its likely conflicts are only `project.pbxproj` (the train regenerates it) and nearby Book Info or Settings lines from fr53f23check, fr88 and dr27check if they merge first. Keep both sides' lines.

## Rules for this branch

- Tonight `make check` runs on this Mac for the release (from about 23:00 or 02:00). Your type-checks then wait for the heavy lock; keep reading and writing meanwhile. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start.
- If a type-check says the disk is short, tell the orchestrator on the board; don't delete what isn't yours.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on.
- Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `build/orchestrator/dec11/fr33fr89rev-report.md`, the handoff.
- `Scripts/agents/briefs/2026-12-11/fr33fr89.md` and `fr33fr89-review.md`.
- `Issues/FR33.md` and `Issues/FR89.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- the docs changed;
- what the changelog should say for both apps (fr33fr89rev's items 16 and 17, corrected if needed);
- anything left, with any decision of yours marked as yours.
