# Flaky tests: Q58, Q59 and Q23 (Opus)

Slug: `flakes`. Issues: Q58, Q59, Q23 (`issuelib show` each).
Branch: make `test/flakes-dec11` from **main** at the commit your launch message names (`git switch -c test/flakes-dec11 <commit>`).

The user's rule: "always spend time tracking down and fixing intermittently failing tests". A test that passes on a retry is a bug to hunt, not a pass: find the cause, fix it, and prove the fix with many runs (`test_iterations`, `docs/developer/testing-github.md`).
Fix the cause in the app when the app is at fault, never by loosening a test or raising a limit (`AGENTS.md`; the user's rule against papering over bugs).

## Items (one commit each)

1. **Q58:** `AudioEditorSelectingTests.testMarkersMovedByEditsAreKeptWhereTheyMoved` passed only on try 2 of 3 in train 1207-0516 (GitHub run 47800684034; evidence in `build/orchestrator/train/trains/1207-0516/` of the main checkout, if still there). Find why it can fail, fix it, and prove it with `test_iterations` (say 50) on GitHub in a hand-sent run of that class.
2. **Q59:** `BrailleEmphasisRoundTripTests.testAMacTableLiblouisCannotReadBackWritesNoEmphasis` passed only on try 2 of 3 in train 1207-0721 (run 47823227080). The same: cause, fix, proof.
3. **Q23:** the GitHub-runner skips of `testARefusedRenderIsReportedAtOnce` and `testARenderHandsTheSynthesizerTheTextGuarded` (`Scripts/agents/runner-skips.conf`) date from before the audio engine became lazy. Remove the skips, run them on GitHub several times (`test_iterations`), and keep a skip only if they still fail, with its reason.

If a run shows a cause outside your files, post a `finding` on the board with the file, and keep to your items.
A test that may crash the host when broken runs only on GitHub (`TestMachine.skipUnlessGitHubRunner`). No test plays sound: speech render tests write to memory only (the user's rule of November 29 allows that).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; this is testing work, which the user allows after 95% is used too); `docs/developer/testing-github.md` (how to send a run by hand and read it; never `gh run watch`).

## Stop

Merge main with `--no-ff`; run `make typecheck-tests REF=<tip>`, `make lint-tests`, and the tools tests; request one last train naming your classes with `--areas editor,braille,speech`; wait with one background `wait-for-result.py`, fix, and repeat until it passes. Report as the shared brief says, at most 50 lines: each cause, the fix, and the iteration runs' ids and counts.
