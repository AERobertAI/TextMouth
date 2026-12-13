# fr84train (Sonnet): take FR84's train, set the editor's limit from its measurement, fix what fails, and finish its docs

Slug: `fr84train`. Issue: FR84 (iPhone), assigned to you. You take over `feature/fr84-iphone-editor-check` at `99357f079` from fr84rev, the Fable reviewer, which has stopped.
**Your branch:** work in your own worktree: `git switch feature/fr84-iphone-editor-check`. No other agent works on it now. It is built on dr27check's branch (`9ad7da0d0`), because FR84 and DR27 change the same five iPhone files and DR27 merges into main first.

## Why

fr84 (Fable) built one editor inside the iPhone app for Edit Text…, Edit Manifest… and Edit Interface Text…. fr84rev (Fable) reviewed it on DR27's branch, fixed two high findings (an edit lost when iOS ends the app, now kept as a draft; a refused save left on disk) and four more, and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr84rev-report.md`, from "Train request" to its end.
2. **The train.** fr84rev's request (agent `fr84rev`, at `99357f07`, 33 classes, `--ios-size`) is in the queue for the train after the B63, FMT55 and DR01 merge gate, with dr27check's before it. Wait in the background with `python3 -I Scripts/agents/wait-for-result.py --agent fr84rev --timeout 240`, run from the main checkout. The train leaves about 00:10 and takes about 90 minutes.
3. **Set the limit from the measurement.** Read the `PHONE_EDITOR_PEAK` lines (`open=`, `edit=`, `save=`, `peak=`, `seconds=`) in the iPhone unit log, and set `largestTextBytes` and `usesTextKit2` in `PhoneFileEditorLimits` from them, under the user's rule that a limit comes from a measurement, never a guess.
   - Leave a margin that ordinary run-to-run noise can't break, and say the figures and your reasoning in a code comment and in your report.
   - If the limit changes, update "8 MB" in `docs/user/reader-on-iphone.md`, and delete the "provisional" paragraph in `PhoneFileEditor.swift`.
4. **Fix every failure** in FR84's or fr84rev's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it in your report.
   - After each fix: the three type-checks clean, then `python3 -I Scripts/agents/build-train.py request --agent fr84train --branch feature/fr84-iphone-editor-check --areas phone,reader-text,settings,transcripts --classes <the failed classes and their neighbours> --ios-size --note "FR84 train fix"`.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
   - Merge any later dr27check commit into your branch before each request (dr27check posts them on the board).
5. **The docs fr84rev listed:** `docs/user/editing-book-text.md`, `docs/user/audiobook-manifest.md`, `docs/user/reader-on-iphone.md`, `docs/architecture/` text-caches-rereads-edits (`doclib affected` finds it), `docs/user/logs.md` (`EDITOR_DRAFT_NOT_KEPT`), and `docs/user/this-macs-folders.md` (Editor Drafts). Follow `docs/agents/writing-docs.md`.
6. **After DR27 merges into main** (the board says when): merge main into your branch with `--no-ff`, resolve, type-check, and request one more train over all of FR84's classes. That train is the evidence for READY.

## Rules for this branch

- Tonight `make check` runs on this Mac for the release (from 02:00 at the latest). Your type-checks then wait for the heavy lock; keep reading and writing meanwhile. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start.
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
- `build/orchestrator/dec11/fr84rev-report.md`, the handoff, and `build/orchestrator/dec11/fr84-report.md`.
- `Scripts/agents/briefs/2026-12-11/fr84.md` and `fr84-review.md`.
- `Issues/FR84.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- the memory figures and the limit you set from them;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps (fr84rev's lines, corrected if needed);
- anything left, with any decision of yours marked as yours.
