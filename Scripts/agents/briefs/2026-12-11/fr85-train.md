# fr85train (Sonnet): take FR85's train to green, and fix fr85rev's findings

Slug: `fr85train`. Issue: FR85 (iPhone), assigned to fr85: comment through the board only.
**Your branch:** in your own worktree, `git switch feature/fr85-iphone-new-from-text` (tip `981c5f762`, from fr85, the Fable builder, which has stopped). No other agent works on it now.

## Why

fr85 (Fable) built FR85: New from Text… on the iPhone's Add to Library, with the Mac's fields, refusals and import path. It requested a train without waiting; none of its tests has run yet. fr85rev (Fable) reviews the diff read-only and posts each finding to you on the board.
The user's rule (November 28): Fable builds; a fresh agent waits on GitHub and fixes. That is you.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr85-report.md` in the main checkout.
2. **The train.** fr85's request (at 981c5f76) rides after the merge gate now running, from about 05:40. Wait for it in the background with `python3 -I -B Scripts/agents/wait-for-result.py --agent fr85 --timeout 300`, run from the main checkout.
3. **Meanwhile, fr85rev's findings** (board messages to you, tag finding): fix each real one with a test that fails without the fix, or say why it is not a defect. Commit each fix on its own.
4. **Fix every train failure** in FR85's classes (`PhoneNewFromTextTests`, `PhoneNewFromTextImportTests`, `NewFromTextUITests`, and the two `ScreenOrderUITests` acceptances), each with its cause stated. A failure in another branch's classes in the same train is not yours: name it.
   - The builder expects the audit in `NewFromTextUITests.testTheScreenHasTheMacsFieldsInTheMacsOrder` to fail: its accepted findings are guesses. Fix a finding in the view where you can; accept one only by its exact words, with a reason that names it. The "partially unsupported" Dynamic Type finding on plain text is FU61's.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
   - After fixes: the three type-checks clean, then `python3 -I -B Scripts/agents/build-train.py request --agent fr85train --branch feature/fr85-iphone-new-from-text --areas phone --classes <FR85's classes and any that failed> --ios-size --note "FR85 train fix"`.
5. **Docs:** add the three new classes to `docs/developer/testing-iphone.md` after merging main (the builder left it: the page conflicted with a queued branch). In `docs/user/adding-books.md`, keep FR84's dropped note and this branch's row when they meet.
6. **READY evidence:** after merging main with `--no-ff`, one train over all of FR85's classes, green.

## Rules for this branch

- Type-checks run one at a time under the heavy lock. The disk is tight; if one stalls on disk, say so on the board. Delete nothing that isn't yours.
- When the orchestrator posts a notice asking agents to hold type-checks (for the release's make check), hold until its "make check ended" notice.
- Run Python from the main checkout only with `-B`: a `__pycache__` folder in its `Scripts/agents` fails the tools tests at merges.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for December 11's night; the week reset at 07:00 on December 12).
- The handoff report above, `Scripts/agents/briefs/2026-12-11/fr85.md` and `fr85-review.md`, and `Issues/FR85.md`.

## Report

At most 25 lines:
- READY or not, at a named tip;
- each failure and each finding, its cause, its fix commit (or why it is not a defect);
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- anything left, with any decision of yours marked as yours.
