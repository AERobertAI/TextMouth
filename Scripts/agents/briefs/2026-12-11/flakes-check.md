# flakescheck (Opus): check and fix the flaky-test fixes before their merge

Slug: `flakescheck`. Issues: Q58, Q59, Q23, Q62 (assigned to `flakes`; comment only as `flakescheck` if you must).

**The branch you check:** `test/flakes-dec11`, tip **aba9ab4f6**, by flakes, on main 7f0ad44e8. 12 files, +293 −48.
**Your branch:** `test/flakes-dec11-check`, made at the tip: `git switch -c test/flakes-dec11-check aba9ab4f6`.

## What flakes says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/flakes-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/flakes.md`.
- **Q58, an app fix** (`f4223a67e`): the audio editor's save marked itself under way before waiting for the marker writes, so a marker queued behind the write in progress was held until the save ended and the edit list could miss a marker added just before Save; the save now waits first. A new test forces that order.
- **Q59, an app change** (`530f408ef`): the check of a Mac braille table timed it once; one stall on GitHub's runner refused the Norwegian table. A table found too slow is now timed up to 3 times, keeping each kind of run's fastest time; the 0.35 s line is unchanged. Test changes `3534b7b66`, `d73d62d9a` (a clock that stands still for the print-only test).
- **Q23** (`e04f2e052`): two entries out of `Scripts/agents/runner-skips.conf` (26 left); on GitHub both tests run and skip themselves with their own reason.
- **Q62** (`e914c2212`): the iPhone large-text test's `swipeThroughTheList` swipes until the row exists or the list stops moving, at most 20, and logs the count.
- **Proofs:** run 48954183532 (50 iterations, 5404 runs, 0 failures); break proof 48949007852 (both new tests failed 20 of 20 with the fixes off; Q62 passed 20 of 20, the row taking 10 swipes in 18 runs and 11 in 2).
- **Its final train** (at 4d99460e, areas editor, braille, speech) is queued; result in `<main checkout>/build/orchestrator/train/results/flakes.md`.

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at:
   - **Q58:** can the save now wait on a marker write that waits on the save (a deadlock), or on a write that never ends? Cancel and close during a save; the new test's order forced by events, not sleeps.
   - **Q59 against the user's rule** that nothing at run time may hide a bug: is timing a slow table again honest measurement of a noisy clock (the fastest of a few samples), or a retry that lets a truly slow table through? Does a truly slow table still get refused every time? What does it cost a person, in time, once per session? If it hides anything, fix it another way.
   - **Q23:** a test that skips itself on the runner is a claim, as a runner skip is: is its reason checked by the test, from what the machine does, and does it run its checks on a Mac where they apply?
   - **Q62:** the stop when the list stops moving: can it stop early on a list still settling?
   - **lean code:** duplication, with its size in lines.
2. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
3. **Wait for flakes's queued train** with one background `python3 -I Scripts/agents/wait-for-result.py --agent flakes`; a failure in its classes is yours to fix; one in another branch's class sharing the train is not: name it and go on.
4. **The docs** flakes listed: `imports-braille-tables.md` ("The check of this Mac's tables"), `testing-tools.md` ("Mac braille table check tests"), `testing-github.md` ("Tests left out": 26 now), `audio-edits.md` (line 178), `testing-iphone.md`'s scroll section and `testing-iphone-audit.md` (line 133). Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says.

## Verification, if you change code

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`; `make lint-tests`, `make lint-docs`, the tools tests.
2. One train with flakes's classes and yours; a proof by `test_iterations` on GitHub for any test whose timing you change.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show Q58 Q59 Q23 Q62`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; your judgment on Q59 and the user's rule; each run's and train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
