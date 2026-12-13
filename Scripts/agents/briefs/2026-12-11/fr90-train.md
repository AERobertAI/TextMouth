# fr90train (Sonnet): take FR90's train to green

Slug: `fr90train`. Issue: FR90 (iPhone), assigned to fr90: comment through the board only.
**Your branch:** in your own worktree, `git switch feature/fr90-iphone-epub-details-check` (tip `67ce203ec`, from fr90rev, the Fable reviewer, which has stopped). No other agent works on it now.
It is stacked on FR33/FR89's branch, `feature/fr33-fr89-iphone-reread-check`, which fr33fr89train is still fixing: FR90 merges into main only after FR33/FR89 does.

## Why

fr90 (Fable) built FR90: the iPhone writes Book Information's details into the library's copy of an EPUB file, keeping the rest of the package as it was. fr90rev (Fable) reviewed it, fixed two medium findings (a size guard on both apps; the Mac's `dc:` prefix on packages that name Dublin Core another way), and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr90rev-report.md` in the main checkout, and fr90's own, `fr90-report.md`.
2. **The train.** fr90rev's request (at 67ce203e) waits in `build/orchestrator/train/held/` and rides after the merge gates, from about 05:35. Wait for it in the background with `python3 -I Scripts/agents/wait-for-result.py --agent fr90rev --timeout 300`, run from the main checkout.
3. **Fix every failure** in FR90's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it.
   - Watch first: the six new `EPUBMetadataKeptBytesTests` tests (never run); the 3,072-case matrix on the simulator; the scrolled interface test (`testAnEPUBsBookInformationOffersToWriteTheFileToo`); `testASavedExportStillOpensAndPassesEPUBCheck` (the validator may be absent on GitHub: if so, say how the test treats that, and whether it should).
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
4. **Before any new request:** merge fr33fr89train's later commits (from `feature/fr33-fr89-iphone-reread-check`) and main, each with `--no-ff`. The reviewer expects `docs/developer/testing-iphone.md` to conflict with DR01 (merged into main after this morning's gate) from FR33/FR89's side, and `project.pbxproj` (regenerate it as `make generate` does; never hand-edit it).
   Then the three type-checks clean, then `python3 -I Scripts/agents/build-train.py request --agent fr90train --branch feature/fr90-iphone-epub-details-check --areas import,library,sheets,phone --classes <FR90's classes and any that failed> --ios-size --note "FR90 train fix"`.
5. **Record from the train's logs** the `FR90-SAVE-TIMING` lines on both apps, and the iPhone app's size.

## Rules for this branch

- Type-checks run one at a time under the heavy lock. The disk is tight (about 11 GB free; the type-check guard stops at 10 GB). If one stalls on disk, say so on the board. Delete nothing that isn't yours.
- When the orchestrator posts a notice asking agents to hold type-checks (for the release's make check), hold until its "make check ended" notice.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for December 11's night; the week reset at 07:00 on December 12).
- The two handoff reports above, `Scripts/agents/briefs/2026-12-11/fr90.md` and `fr90-review.md`, and `Issues/FR90.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines, the `FR90-SAVE-TIMING` lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps, including that the 0.6.8 sentence saying the Mac's save can still crash on a crafted EPUB is no longer true;
- what the iPhone still lacks, with why, and anything left, with any decision of yours marked as yours.
