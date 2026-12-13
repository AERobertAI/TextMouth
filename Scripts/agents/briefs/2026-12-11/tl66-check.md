# tl66check (Fable): check TL66 and fix what you find, on fix/tl66-test-tries-check

Slug: `tl66check`. Issue: TL66 (read `Issues/TL66.md`), assigned to tl66.
**Your branch:** in your own worktree, `git switch -c fix/tl66-test-tries-check fix/tl66-test-tries` (tip `3f31bde86`).

## Why

TL66 fixes `Scripts/agents/test_tries.py`, the tool that finds the tests that passed only on a later try in a train's results. The user's rule is that a pass on a retry is a bug to hunt, so a defect here hides exactly what the user wants found.

tl66's two commits:
- `ef42e17fc` counts a try by its STARTED line, and reads `-test-iterations` runs as iterations, not retries;
- `3f31bde86` documents the summary's RETRIED and ITERATIONS lines.

Its tools tests passed (1512). This check spends the last of the week's Fable window (the user wants it at 0).

## Your task

1. **Read the code:** the diff (`git diff main...fix/tl66-test-tries`), the issue, and how a train's result flows through `Scripts/test/testkit.py`, `Scripts/agents/merge_shards.py` and `test_tries.py` into the summary's RETRIED and ITERATIONS lines.
2. **Look for real defects,** most serious first:
   - **A retry the tool can miss:** a result line cut or spliced in another way, a test name with unusual characters, a crash in the middle of a try, a shard merge that loses a STARTED line, or the iPhone's results as well as the Mac's.
   - **A wrong count:** a deliberate iteration counted as a retry, or a retry counted as an iteration.
   - **A summary change other tools depend on:** anything in what the summary says that the merge tools or `Scripts/agents/build-train.py` read.
   - **The tests:** one that cannot fail, or one that doesn't cover what it names.
3. **Post each finding to the orchestrator on the board as soon as you have it,** before fixing it: `--to orchestrator --tag finding`. Your usage may end at any time.
4. **Then fix it** on your branch, with a test that fails without the fix, and commit each fix on its own.
5. **Run the checks:**
   - the tools tests, `python3 -I -B -m unittest discover -s Scripts/agents/tests`, from your worktree;
   - `make lint-docs` and `doclib check`, if you change docs.

No train: these tools run on a train's results, so the next merge gate exercises them. No app build, no app test run.

## Rules

- Run Python only with `-B`.
- Every `rm` takes a literal or relative path.
- Never push, and never merge into main.

## Report

At most 15 lines:
- each finding with its severity, board message number and fix commit;
- the tools tests' Ran line;
- what you did not get to;
- where you stopped, if your usage ran out.
