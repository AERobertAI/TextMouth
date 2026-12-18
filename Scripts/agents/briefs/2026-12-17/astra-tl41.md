# TL41: a Mac test stopped at its time allowance counts as no failure (GPT-6.3 Astra)

Slug: `astra-tl41`. Issue: TL41 (`issuelib show TL41`), assigned to you.
Branch: make `fix/tl41-timed-out-tests-astra` from local `main` (`git switch -c fix/tl41-timed-out-tests-astra main`).

A train's result is how every agent and the orchestrator learn whether a branch passed, so a failure the readers drop is a failure nobody sees (the user's rule: a hidden failure is a bug to hunt).

## Items (one commit each, with its tests)

1. **A failure with no location is a failure.** On the Mac, a test XCTest stops at its time allowance prints `FAILED Class.test` with no ` at <file>:<line>` (TL41), and `Scripts/agents/test_tries.py` writes the same bare form in some runs. `build-train.py`'s `summarize` and `merge_shards.py`'s kept lines both require ` at `, so such a test vanishes: the result says 0 failures while its Executed line counts one. Count and name it in both readers, and in anything else that reads those lines (find them: `grep -rn "FAILED " Scripts/agents Scripts/test`). Build each test from the real line shapes: find a real time-allowance line in the repository's fixtures or test data if one exists; otherwise build it from the shape TL41 quotes and say so in your report.
2. **Left out, and told why.** When a train's retry (the build again without the branches whose files broke it) itself fails on GitHub, the branches left out go back in the queue and are told only that GitHub failed. Tell them their own build broke, with their errors, as the first attempt would have.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL41 TL66`; `Scripts/agents/build-train.py` (`summarize`, the retry), `Scripts/agents/merge_shards.py`, `Scripts/agents/test_tries.py`, and their tests in `Scripts/agents/tests/`.

## Stop

Python only, so no train and no type-check: run your test files, then the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`, about 10 minutes; give its counts; run them without the heavy-work lock, which is for builds). Never run a real train or touch the train's queue. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines.
