# Q67: the shard-plan tests parse every Swift test file at each `plan()` call (GPT-6.3 Astra)

Slug: `astra-q67`. Issue: Q67 (`issuelib show Q67`), assigned to you.
Branch: `fix/q67-plan-shards-parse-once-astra`, made for you from local `main`.

`Scripts/agents/tests/test_plan_shards.py` took 471 seconds alone at a load average of about 17: about 8 minutes of every whole tools run, which every merge gate and every agent's report runs. Each `plan()` call reads every Swift unit-test file through `ios_ui_tests.unit_counts` (`Scripts/agents/ios_ui_tests.py`, about line 486); one call takes 2.2 seconds on an idle Mac.

## Items (one commit each)

1. **Measure first.** Time the file alone and count its `plan()` calls, the time of one call and the load average (`uptime`) at the time. These are the "before" figures of your report.
2. **Parse once in the tests.** Every test that doesn't test the parsing takes the counts from one parse of the real files, or from a patched `ios_ui_tests.unit_counts` with a small table where the test only needs some classes. Choose whichever reads more plainly. At least one test still parses the real files and checks that `plan()` uses what the parse found. Keep every assertion: each test still proves what it proved, and the file's test count stays the same.
3. **Only if `plan()` itself parses the same files twice in one call** (in the tool, not the tests): make it parse once per call, with a test. If it doesn't, say so in one line.
4. **Measure again**: the file alone, and the whole tools run, with the load average at each.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show Q67`; `Scripts/agents/tests/test_plan_shards.py`; `Scripts/agents/ios_ui_tests.py`'s `unit_counts`, `test_counts` and `plan`.

## Stop

No Swift, so no train and no type-check. Run `python3 -I -B -m unittest discover -s Scripts/agents/tests` (give its counts and time; never under `run_locked.py`), your file alone, and `Scripts/check-selftest.sh`. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, in at most 30 lines: the before and after times, the test counts, and documentation wording if any (edit no Markdown).
