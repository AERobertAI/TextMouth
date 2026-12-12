# goldenscheck (Sonnet): check Q52's re-recorded goldens before their merge

Slug: `goldenscheck`. Issue: Q52 (assigned to `goldens`; comment only as `goldenscheck` if you must).
**The branch you check:** `test/goldens-macos27`, tip **f5a645bc2**, by goldens. **Your branch:** `git switch -c test/goldens-macos27-check f5a645bc2`.

## Claims to check

Report: `<main checkout>/build/orchestrator/dec11/goldens-report.md`; brief: `Scripts/agents/briefs/2026-12-11/goldens.md`.
- A hand-sent request key `update_goldens` records the document goldens on GitHub and returns them through `run.log` (`Scripts/agents/runner_goldens.py`, with 8 tests in `test_runner_goldens.py` and 1 in `test_run_on_runner.py`).
- The 32 macOS-dependent goldens were recorded on macOS 27.0.1 (run 48948310365); each differs from main's only in its `macOS: 26.3` line, now `macOS: 27.0`.
- The two `DocumentGoldenTests` entries are out of `Scripts/agents/runner-skips.conf`. (`test/flakes-dec11` removes two other entries; after both merge there are 24.)
- Its last train (classes `DocumentGoldenTests,TextPipelineGoldenTests`, area `import`) rides train 1212-0543; result in `<main checkout>/build/orchestrator/train/results/goldens.md`.

## Your task

1. Confirm the 32 files differ from main only in that line (`git diff main...test/goldens-macos27 -- <the goldens folder>`), and that no golden outside the 32 changed.
2. Review `runner_goldens.py` and the run-on-runner hook: it can write only into the run's own results, never into the repository's goldens on the runner's own say; a malformed or truncated `run.log` is refused with a clear message; the checksums are checked; nothing private leaves in `run.log`.
3. Wait for the train with one background `python3 -I Scripts/agents/wait-for-result.py --agent goldens`; confirm both `DocumentGoldenTests` methods ran (not skipped) and passed on GitHub's macOS 27.
4. Fix what you find on your branch; write the docs goldens listed: `docs/developer/testing-goldens.md` ("The PDF golden's macOS version", "Recording new goldens") and `docs/developer/testing-github.md` ("Tests left out", "Probes").

## Verification, if you change code

The tools tests; `make lint-docs`; a train if Swift or a golden changes.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work this task to its end at a normal pace); `issuelib show Q52`.

## Report

At most 30 lines: first line, whether you changed anything and which files; each finding and what you did; the train's id and exact Executed lines; what you left for the merge.
