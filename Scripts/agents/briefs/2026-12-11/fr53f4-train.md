# fr53f4train (Sonnet): take FR53 F4's train to green, and finish its docs

Slug: `fr53f4train`. Issue: FR53 (iPhone), held by fr53f23check for F2 and F3: comment through the board only.
**Your branch:** work in your own worktree: `git switch feature/fr53-f4-opml-feedinfo-check` (tip `5aa766698`, from fr53f4rev, the Fable reviewer, which has stopped). No other agent works on it now.

## Why

fr53f4 (Fable) built FR53's phase F4 on the iPhone: Import OPML…, Export OPML… and Refresh All Feeds Now under Feeds in Settings; Feed Info's "Downloads go to" and "This Feed's Settings"; the word after a refresh the person asked for; Move to Library… on a downloaded episode's row. fr53f4rev (Fable) reviewed it, fixed three medium findings with tests, and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr53f4rev-report.md` in the main checkout, and fr53f4's own, `fr53f4-report.md`.
2. **The trains.** Two requests wait in `build/orchestrator/train/held/`, the builder's (`fr53f4`, at 3f413388) and the reviewer's (`fr53f4rev`, at 5aa76669). They go back to the queue after the release's merge-gate train leaves (about 03:00), and ride the train after it.
   Wait for the reviewer's result in the background with `python3 -I Scripts/agents/wait-for-result.py --agent fr53f4rev --timeout 300`, run from the main checkout. Read the builder's result too, `results/fr53f4.md`, when it comes.
3. **Fix every failure** in F4's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it in your report.
   - Watch first: `FeedInfoUITests`. An audit finding there is probably real: fix it in the view, or accept it by its words only with a reason that names it. The "partially unsupported" Dynamic Type finding on plain text is FU61's: accept it as the other screens do, and name it for FU61.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
   - After each fix: the three type-checks clean, then `python3 -I Scripts/agents/build-train.py request --agent fr53f4train --branch feature/fr53-f4-opml-feedinfo-check --areas feeds,phone,settings --classes <the failed classes and their neighbours> --ios-size --note "FR53 F4 train fix"`.
4. **After a green train**, change `formats-list.md`'s "iPhone: not checked" for OPML, and the docs fr53f4rev named.
5. **After F2 and F3 are in main** (the board says when): merge main into your branch with `--no-ff`, resolve, type-check, and request one more train over all of F4's classes. That train is the evidence for READY.

## Rules for this branch

- **No type-check before my board post** whose topic begins "make check ended" (the release's `make check` runs now and starts only when no type-check runs). Read and write meanwhile.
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
- The two handoff reports above, and `Scripts/agents/briefs/2026-12-11/fr53f4.md` and `fr53f4-review.md`.
- `Issues/FR53.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps (fr53f4rev's lines, corrected if needed), and what the iPhone still lacks, with why;
- anything left, with any decision of yours marked as yours.
