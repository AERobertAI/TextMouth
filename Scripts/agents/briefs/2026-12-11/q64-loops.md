# q64fix: the interface tests' search loops stop at their first success (Q64)

You are q64fix, on Sonnet. Make the branch `fix/q64-ui-test-loops` from `main` in your own worktree.
Read `AGENTS.md` first, and `Issues/Q64.md`, which has the facts.

## Why

Gate B1b (train 1213-1237) failed one test: `LanguagePickerUITests.testArabicLaysTheScreenOutFromRightToLeft` ran past its 5 minutes.
It had passed in 147 to 278 seconds in the 25 trains before.
The cause is in the run's step log: a `for _ in 0..<15 where !isReady() { … }` loop does not stop when `isReady()` holds.
It skips the body but still asks `isReady()` on every turn left, and each ask queries the app.
In gate B1b the row was ready at 70 seconds, and the loop asked about 28 more times, with no swipe, until 168 seconds.
The gate's five branches wait on this fix, so it rides in their next gate. No class train of its own: the orchestrator reviews your diff and files the gate.

## Task

1. Add one helper to `TextMouthiOSUITests/TextMouthUITestCase.swift` that does a step until a condition holds, at most a number of times, and returns whether it held.
   It asks the condition before each step and once after the last, and never again once it holds.
   Make it `static`, or otherwise callable from a teardown block without capturing the test case.
   Let a step throw (`rethrows`), since some loops `try waitUntilStill(app)`.
   Its comment says what it replaces and why, and cites Q64.
2. Use it in all 13 places that Q64 lists: `LanguagePickerUITests.swift` 32 and 72, `BrailleSettingsUITests.swift` 78 and 93, `ExportUITests.swift` 284, 298 and 313, `InterfaceTextExportUITests.swift` 16, `SyncSettingsUITests.swift` 76 and 80, and `TextMouthUITestCase.swift` 183, 384 and 391.
   Keep each loop's meaning exactly the same: the same number of turns, the same steps, the same direction changes, the same waits inside the condition (`waitForExistence(timeout: 3)`), and the same assertions after.
   - In a two-direction loop (`for goingUp in [true, false]`), the second direction does not run once the first has succeeded.
   - Line 183's condition is positive (`where button.exists && …`): the helper's condition is its negation.
   - `choose` in `LanguagePickerUITests` stops swiping when the sheet is gone (`guard … else { break }`). Keep that, for example with a step that can say "stop".
   - Where the code after a loop asks the condition again only to assert it, you may assert the helper's result instead, with the same message.
   - Leave alone the `for … where` loops that are filters: `LanguagePickerUITests.swift:80` (once per title), `InterfaceTextExportUITests.swift:45` (a local Bool), and `TextMouthUITestCase.swift:914` (a constant list).
3. In a separate commit, add a rule to `make lint-tests` (`Scripts/test/trap-lint.py` or `Scripts/test/test-diff.py`, whichever fits; read both first).
   The rule flags an added `for _ in … where` line in `TextMouthiOSUITests/` or `TextMouthUITests/`, says why, and names the helper.
   Test the rule wherever those scripts' tests live, and run the tools tests (1505 on `main`).
4. Find the docs that describe the shared interface-test helpers with `doc-library` (for example `testing-iphone.md` and `testing-iphone-shared.md`).
   Add the helper and its reason in one or two sentences. Follow `docs/agents/writing-docs.md`.
5. Run `make typecheck-ios-tests`, `make lint-tests`, `make lint-docs`, `doclib lint --against main` and `doclib check`, and get them clean.

## Rules

- This Mac starts no iPhone simulator and runs no hosted test suite. Type-checks only.
- Never run `make build`, `run`, `open`, `release`, `install`, or a plain `make`; never codesign or `security`.
- Every `rm` takes a literal or relative path.
- No push and no merge into `main`. Stage named files only; never `git add -a`, `-u` or a folder.
- Never read or write `~/.TextMouth`. Never search from `/` or the home folder.
- Register on the board (`agent-bbs`), claim your files, and post when you are done.
- `make check` holds the heavy lock from 23:00 tonight; finish before then.
- The disk has about 15 GB free. If a type-check refuses for lack of room, say so; delete nothing outside your own worktree and scratch.
- No new features. Change nothing in the app.

## Report

At most 25 lines: the tip, the commits, each of the 13 loops in one line (its file, its line, and anything that was not a plain swap), the check results as their summary lines, and anything left.
