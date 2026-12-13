# b70fix (Sonnet): room for the iPhone interface tests, with class times from measurements

Slug: `b70fix`. Issue: B70 (read it: its description has the measured times).
**Your branch:** in your own worktree, `git switch -c fix/b70-ios-ui-room main`.

## Why

The iPhone interface tests run in up to four jobs on GitHub (`.github/workflows/tests.yml`, job `ios`).
- Each job's "Run the iPhone interface tests" step has a 55-minute limit.
- `Scripts/agents/run-ios-ui-tests.py` keeps its tests within a budget cut from that limit (`STEP_BUDGET_MINUTES`, `SETTLE_MINUTES`).
- `Scripts/agents/plan_shards.py` balances the jobs with `Scripts/agents/ios-class-times.json`.

In run 49099092713 (train 1213-0535) the four steps took 46.5, 53.5 (stopped at the limit), 45.3 and 44.1 minutes. `ScreenOrderUITests` is recorded at 194 s but takes about 800 s, and correcting that alone fails the planner's own test (`test_every_iphone_job_of_a_full_suite_leaves_its_interface_run_minutes_to_spare_after_the_wait`).

Every iPhone feature branch waiting for the next merge gate adds interface tests, so that gate's full suite would overrun, and a spurious failure costs a whole train (about 90 minutes). The user wants today spent getting the waiting branches checked and merged; this fix is what lets the gate hold them.

## Your task

1. **Measure.**
   - Each interface-test class's total time, from the `ios-ui.log` of recent trains in the main checkout (`build/orchestrator/train/trains/<id>/ios-ui.log`): at least 1213-0129, 1213-0236, 1213-0410 and 1213-0535, and later ones as they land. A class split over jobs is summed.
   - Each step's duration (set-up, the wait, the tests), from `gh run view <run> --repo AERobertAI/TextMouth --json jobs` (read-only).
   - Write the measured times into `ios-class-times.json`, keeping its format. Your report says which classes moved, and by how much.
2. **Room** (the orchestrator's decision, not the user's rule).
   - Raise the interface-test step's limit and the script's budget enough that a full suite's iPhone jobs, planned with the measured times, keep at least 10 minutes to spare after the wait.
   - Raise the job's own timeout to match.
   - The comments beside the numbers say where each number comes from.
   - If raising the limits can't give that room inside a job timeout you judge sane, say so on the board (to orchestrator) and propose a fifth iPhone job; don't build it unasked.
3. **Tests:** the planner's tests pass with the new numbers. Add one that fails when a class's measured time would overfill a job.
4. **Docs:** wherever the iPhone jobs' limits are described stays current: `docs/developer/testing-github.md` and the workflow's own comments.
5. **Train:**
   - Request it: `python3 -I -B Scripts/agents/build-train.py request --agent b70fix --branch fix/b70-ios-ui-room --areas phone --classes <one short interface-test class> --note "B70: the interface-test limits"`.
   - It only has to show the workflow runs with the new limits; the next merge gate takes your branch first and runs the full suite with it.
   - Wait for it in the background with `python3 -I -B Scripts/agents/wait-for-result.py --agent b70fix --timeout 300`, run from the main checkout, and fix anything it shows.

## Rules

- Run Python from the main checkout only with `-B`.
- Every `rm` takes a literal or relative path.
- Never push, except through the train tools. Never merge into main.
- No test runs on this Mac except the tools tests, and nothing here starts an iPhone simulator.

## Checks

- The tools tests: `python3 -I -B -m unittest discover -s Scripts/agents/tests`, from your worktree.
- `make lint-docs` and `doclib check`.

## Report

At most 20 lines:
- the commits;
- the measured class times that moved;
- the new limits, and where each comes from;
- the planner's spare minutes for a full suite;
- the checks;
- the train's result.
