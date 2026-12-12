# Q52: re-record the 32 macOS-dependent golden files on macOS 27 (Sonnet)

Slug: `goldens`. Issue: Q52 (`issuelib show Q52`).
Branch: make `test/goldens-macos27` from **main** at the commit your launch message names.

## The gap

The 32 golden tests whose output depends on macOS were recorded on macOS 26.3. GitHub's runner is on macOS 27.0.1 and this Mac on macOS 27.2.1, so they skip in both places, and nothing checks those readers' output against a golden file.

## Items

1. Find the 32 tests and how a golden names its macOS (`doclib find golden`; the golden test helpers). Say how the skip decides: by the major version, the minor, or the full version.
2. Re-record them on GitHub's runner (the version every train and suite runs), in a hand-sent run that records and returns the files (`docs/developer/testing-github.md`; never `gh run watch`). Recording on this Mac means the hosted suite here, which only `make check` runs at night: don't.
3. Read every changed golden against the old one, and explain each difference in one line (a macOS change in a system reader, or a change in TextMouth). A difference you can't explain is a finding: post it on the board and leave that golden as it was.
4. Make the rule fit both machines: if goldens compare by major version, the Mac's `make check` runs them too; if by the full version, say what that costs, and recommend.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; this is testing work, which the user allows after 95% is used too).

## Stop

Merge main with `--no-ff`; run `make typecheck-tests REF=<tip>`, `make lint-tests`, and the tools tests; request one last train naming the 32 tests' classes; wait with one background `wait-for-result.py`, fix, and repeat until it passes (the goldens run there, not skip: say how many ran). Report as the shared brief says, at most 40 lines.
