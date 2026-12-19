# TL85: a train keeps its place in TestBuild's line through its run's re-runs (GPT-6.3 Astra)

Slug: `astra-tl63` (the conversation that built TL63 and TL75). Issue: TL85 (`issuelib show TL85`), assigned to you.
Branch: `fix/tl85-train-holds-line-astra`, made for you from local `main`, in the same worktree path as TL63.

**What happened.** Gate B's train 1218-0908 lost a runner for iPhone job 8. Its run's first attempt ended as a failure at 10:59:44, and the train re-ran the lost job. In that gap, b7164check's hand-sent sender found no unfinished run on TestBuild (`github_run.active_runs()`) and pushed at 10:59:57, and the workflow's concurrency group cancelled the gate's re-run. The issue has the timeline from GitHub's records.

## Items (one commit each, with its tools tests)

1. **The train keeps its place.** Hold the train's place in TestBuild's push line (the TL75 ticket queue) until its run's last attempt has ended, re-runs of lost jobs included, as a hand-sent run holds it for its whole run (TL82). A sender behind it waits for that, not only for `active_runs()` to come back empty.
   - Find where the train re-runs a lost job (`LOST_RUNNER_WORDS` in `github_run.py`), and the path from its push to the end of its wait.
   - A train killed or frozen mid-run must not hold the line forever: keep the TL75 rules for dead tickets and deadlines.
2. **Say who cancelled.** When a train's run ends cancelled because another push came, the train's result says so and names that run.
3. **Tests** with stand-in runs and clocks:
   - A run whose failed attempt is re-run is never seen idle by a waiting sender.
   - A dead train's ticket still lets the next sender go.
   - The cancelled-by-a-push wording appears.

   Undo each change and say which tests fail.

## Stop

Run the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`), then `Scripts/check-selftest.sh` if you touch a gate, and merge main with `--no-ff`. No train, no type-check, and no push of any kind. Don't merge into main: the orchestrator merges it after gate B. End your turn with your report (at most 30 lines), including the documentation wording for `docs/developer/testing-github.md` (edit no Markdown).
