# TL37 and Q66: two tools tests that fail for the wrong reason (Claude Sonnet 5.5)

Slug: `toolstests`. Issues: TL37 and Q66 (`issuelib show TL37 Q66`, with their comments), assigned to you.
Branch: `fix/tl37-q66-tools-tests`, from local `main`.

## Items (one commit each)

1. **TL37:** `Scripts/agents/tests/test_build_train.py` run alone fails (its lock tests meet the real disk guard), and passes in the whole folder only because another file imports `heavy_lock_case` first. Make it pass alone and in the whole run, as `test_run_ios_ui_tests.py` does; then check every file in `Scripts/agents/tests/` runs alone (`python3 -I -B -m unittest Scripts/agents/tests/<file>`), and fix any other that depends on another's import. Say which gate runs which files: the merge gate runs the whole folder; say whether `check-selftest.sh` leaves any out.
2. **Q66:** `test_run_suite.py`'s `test_a_passing_run_prints_its_executed_line_and_exits_zero` failed once (board #8759): its zero silence threshold lets the watchdog warn just before the child's last line. Give this test a threshold it can't reach; keep zero only for the test of a child that outlives its output. Run the file 200 times and give the count.

No test may read the real disk, the real lock, or the live queue (about 20 compiles wait in it tonight).

## Stop

Python only, so no train: run `python3 -I -B -m unittest discover -s Scripts/agents/tests` directly (never under `run_locked.py`) and give its counts. Merge main with `--no-ff` before your report. Report as `common.md` says, at most 30 lines, with any documentation wording (edit no Markdown).
