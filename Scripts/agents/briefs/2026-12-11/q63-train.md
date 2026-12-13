# q63train (Sonnet): take Q63's train to green, and fix q63rev's findings

Slug: `q63train`. Issue: Q63, assigned to q63fix: comment through the board only.
**Your branch:** in your own worktree, `git switch fix/q63-error-descriptions` (tip `6bd537d06`, from q63fix, the Fable builder, which has stopped). No other agent works on it now.

## Why

q63fix (Fable) made the 13 library error enums describe themselves (`SelfDescribingCase`). The libraries are built without reflection metadata (TL28), so until now a failing test printed such an error as `TypeName(rawValue: N)`; now it prints the case and its values. q63fix also added `make lint-error-text`, a ratchet against the gap coming back. Its train is queued at 3d77bc35; none of its tests has run yet. q63rev (Fable) reviews the diff read-only and posts each finding to you on the board.
The user's rule (November 28): Fable builds; a fresh agent waits on GitHub and fixes. That is you.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/q63fix-report.md` in the main checkout.
2. **The train.** Wait for q63fix's train in the background: `python3 -I -B Scripts/agents/wait-for-result.py --agent q63fix --timeout 300`, run from the main checkout.
3. **Meanwhile, q63rev's findings** (board messages to you, tag finding): fix each real one with a test that fails without the fix, or say on the board why it is not a defect. Commit each fix on its own.
4. **Fix every train failure** in Q63's classes (`PDFTextRecognizerTests`, `CaseDescriptionTests`), each with its cause stated.
   - The builder expects an expected text in `CaseDescriptionTests` to differ from what the real modules print. Take the real text from the run, check that it is the case and its values, and fix the expectation, not the description.
   - A failure in another branch's classes is not yours: name it.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass.
5. **Docs:** one sentence on `make lint-error-text` in `docs/developer/testing-tools.md` (the rules are in `docs/agents/writing-docs.md`).
6. **READY evidence:**
   - Merge main with `--no-ff` (main is taking B63, FMT55 and DR01 now).
   - Run the three type-checks clean.
   - Request one train over Q63's classes and the builder's areas, and get it green: `python3 -I -B Scripts/agents/build-train.py request --agent q63train --branch fix/q63-error-descriptions --areas feeds,pdf,tar,readers,braille,web,audio --classes PDFTextRecognizerTests,CaseDescriptionTests,<any that failed> --mac-size --note "Q63 READY evidence"`.

## Rules for this branch

- Type-checks run one at a time under the heavy lock. The disk is tight; if one stalls on disk, say so on the board. Delete nothing that isn't yours.
- When the orchestrator posts a notice asking agents to hold type-checks (for the release's make check), hold until its "make check ended" notice.
- Run Python from the main checkout only with `-B`: a `__pycache__` folder in its `Scripts/agents` fails the tools tests at merges.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-tests`, `make typecheck-ios` and `make typecheck-ios-tests`;
- `make lint-tests`, `make lint-error-text` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- `make check-selftest`.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for December 11's night).
- The handoff above, `Scripts/agents/briefs/2026-12-11/q63-fix.md`, this brief's companion `q63-review.md`, and `Issues/Q63.md`.

## Report

At most 20 lines:
- READY or not, at a named tip;
- each failure and finding, its cause, its fix commit (or why it is not a defect);
- the trains' exact Executed lines and the Mac app's size;
- the checks' results;
- anything left, with any decision of yours marked as yours.
