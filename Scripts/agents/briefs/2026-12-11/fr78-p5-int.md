# FR78 phase 5: wait for the train, fix, and prove (Opus, from the Fable builder's handoff)

Slug: `fr78p5int`. Issue: FR78 (assigned to `fr78p5`; comment only as `fr78p5int` if you must).
Branch: work on `feature/formatted-text-p5` itself (tip f938f5724), in your own worktree: `git switch feature/formatted-text-p5` (if git says it is checked out in another worktree, make `feature/formatted-text-p5-int` from f938f5724 instead and say so).

## The handoff

`fr78p5` (Fable) built phase 5 of `research/RENDERED-VIEW-BUILD-2026-12-07.md`: Formatted Text shows an EPUB's, an HTML book's, a DAISY 2.02 book's, or a web archive's own document, with its pictures, tables, MathML, footnote links and style, on the Mac and the iPhone; the setting Use the book's style. About 1,840 lines of app code, 1,220 of tests, 689 of catalog.
Its whole report, with the handoff note: `<main checkout>/build/orchestrator/dec11/fr78p5-report.md`. Read it first.
Its train request is queued (results in `<main checkout>/build/orchestrator/train/results/fr78p5.md`, and a board post to `fr78p5`); its 11 hosted web view tests have never run, so that train is their first run.

## Items

1. Start one background `python3 -I Scripts/agents/wait-for-result.py --agent fr78p5` and, while it waits:
   - run `make typecheck-ios` (the builder skipped it: the lock's queue was nine deep) and the tools tests at the tip (the builder's run predates `339cdc4fa` and both main merges);
   - read the diff (`git diff main...feature/formatted-text-p5`) for the handoff's risks: the path rule, the network block, the alignment floors, and that nothing in the reader or parsers changed.
2. Read the whole result (Making each train count, in `docs/agents/working-with-agents.md`): the Mac and iPhone lines, both sizes, every failure, the `FORMATTED_OWN_FIXTURE` lines (`alice.epub` must pass the floor on every chapter).
3. Fix each failure at its cause, never by loosening a test, raising a limit, or skipping it on the runner; commit, type-check, request again as `--agent fr78p5int` with the classes and areas the builder named, and wait again. Repeat until the train passes on both apps.
4. If `b58` merges into main first (the orchestrator posts it), merge main with `--no-ff`: its change to `textmouth.show` (a sixth argument) and the coordinator's `paint` meets yours in `show` and `becomeReady()`; keep both.

You are not the reviewer: an Opus checker reviews phase 5 after your green train. Note anything you see for it in your report.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; waiting for and fixing a train is testing work, which the user allows after 95% is used too); `Scripts/agents/briefs/2026-12-11/fr78-p5.md` (the builder's brief).

## Report

At most 40 lines: the branch and tip; each train's id and exact Executed lines (Mac and iPhone) and both sizes; each fix with its cause; the alignment scores; what the checker should look at.
