# TL64 and TL46: the usage watchers crash when a window has no reading (Gemini 4 Neon)

Slug: `gemini-tl64`. Issues: TL64 and TL46 (`issuelib show TL64 TL46`), the same bug filed twice, assigned to you.
Branch: make `fix/tl64-usage-none-gemini` from **70462b1f4** (`git switch -c fix/tl64-usage-none-gemini 70462b1f4`).

The orchestrator runs two small Python watchers in the background: `Scripts/agents/wait-for-usage-reset.py` (exits when a spent usage window has headroom again, so the orchestrator is woken at the weekly reset) and `Scripts/agents/usage-watch-unscoped.py` (exits when a window runs low). Both read the JSON of the `claude-usage-left` script, whose windows each have `left_pct`, `used_pct`, `resets_at`, `reset_in_human`, and `status`. While a window resets, and whenever a plan has no such window, `left_pct` and the reset fields are `None` (on December 17 the "5-hour session" window read `None` all afternoon).

On December 5 and again on December 12, at the weekly reset it was waiting for, `wait-for-usage-reset.py` died at line 74, `f"{each['left_pct']:.0f}% LEFT"` ("TypeError: unsupported format string passed to NoneType.__format__"), exiting 1 instead of 0. `usage-watch-unscoped.py` already skips a window with no figure; check it anyway.

## Items (one commit each, with its test)

1. **`wait-for-usage-reset.py`.** A window whose `left_pct` is `None` is "not yet known": it is never counted as spent or as reset, the watcher keeps waiting, and wherever the script prints a window it prints "unknown" for a missing figure and a missing reset time. It exits 0 exactly when a window it saw spent has headroom again, whatever the other windows read.
2. **The tests,** in `Scripts/agents/tests/` (a new `test_usage_watchers.py`, following the style of the files beside it): feed each script a sequence of readings without the network or the real usage script (find how the script gets its reading and replace that one call in the test, or pass a fake script path), including a reading whose window has `left_pct` and `reset_in_human` both `None`, a reset that happens while another window reads `None`, and the alert of `usage-watch-unscoped.py` printing beside a `None` window. No test may sleep for real: make the wait injectable, or keep it to a few milliseconds.
3. **One comment line in each script** naming the case, so the next reader knows why the guard is there.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL64 TL46`; the two scripts; one test file in `Scripts/agents/tests/` for the style.

## Stop

No Swift changes, so no train: run `python3 -I -B -m unittest discover -s Scripts/agents/tests` (about 7 minutes; give its counts) and your new file alone. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines.
