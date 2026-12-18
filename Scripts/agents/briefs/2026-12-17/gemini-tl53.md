# TL53: record-merge.py puts a later counts sentence before an earlier note (Gemini 4 Neon)

Slug: `gemini-tl53`. Issue: TL53 (`issuelib show TL53`), assigned to you.
Branch: make `fix/tl53-record-merge-notes-gemini` from local `main` (`git switch -c fix/tl53-record-merge-notes-gemini main`).

`Scripts/agents/record-merge.py` writes one sentence into the TODO's counts line at every merge, so the line is the project's merge history in order.

## Items (one commit each, with its tests)

1. **`insert_counts`** places a new sentence after the last record sentence of either kind on that line: a counts sentence or a note (`After the ... merge ...:`). It looks only within the line holding the last counts sentence, so text elsewhere in the TODO is never taken for one. A test pins a note followed by a counts sentence, in order.
2. **The one-time repair** as an option of the script (for example `--reorder-notes`, with a dry run that prints the line it would write), which moves drifted notes back to their merges' places by the order of the commits that recorded them (`git log -S`), with a test on a small fixture TODO and fixture history. **Don't run it on the real TODO** in your branch: the orchestrator records merges into that line all night, so it runs the repair on main after your merge.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL53`; `Scripts/agents/record-merge.py` and its tests in `Scripts/agents/tests/`.

## Stop

Python only, so no train: run your test file and the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`, about 10 minutes; give its counts). Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines.
