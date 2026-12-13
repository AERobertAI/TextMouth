# dr32train (Sonnet): take DR32's train, fix what fails, and finish its docs

Slug: `dr32train`. Issue: DR32 (iPhone). You take over `feature/dr32-iphone-text-rules-check` at `7db48fccd` from dr32rev, the Fable reviewer, which has stopped.
**Your branch:** work in your own worktree: `git switch feature/dr32-iphone-text-rules-check`. No other agent works on it now.

## Why

dr32 (Fable) gave the iPhone the Mac's Text tab: the text rules, Repeated Symbols, Import Rules… and Export Rules… for a .pls lexicon, Reset to Defaults, and the .pls refusal's advice. dr32rev (Fable) reviewed it, fixed three medium and three low findings, moved its changes apart from fr53f23check's, and requested a train without waiting.
The user's rule (November 28): Fable builds and reviews; a fresh agent waits on GitHub and fixes. That is you. Don't review the branch again: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/dr32rev-report.md`, from "Train" to its end.
2. **The train.** dr32rev's request (agent `dr32rev`, at `7db48fcc`, areas `speech,settings,phone,import`, 103 classes, `--ios-size`) is in the queue for the train after the B63, FMT55 and DR01 merge gate. Its result is written to `build/orchestrator/train/results/dr32rev.md` and posted on the board.
   - Wait with a background loop on that file, not by polling in the foreground. The train loop may pause around 00:10 until the orchestrator restarts it; that's expected.
   - Watch first: `PhoneTextRulesUITests` (5 tests, never run). If the audit flags the two new text fields, accept them with `.swiftUITextField`, as the app's other fields are.
3. **Fix every failure** in DR32's or dr32rev's classes, each with its cause stated. A failure in another branch's classes in the same train is not yours: name it in your report.
   - After each fix: the three type-checks clean, then `python3 -I Scripts/agents/build-train.py request --agent dr32train --branch feature/dr32-iphone-text-rules-check --areas speech,settings,phone,import --classes <the failed classes and their neighbours> --ios-size --note "DR32 train fix"`.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
4. **After FR53 F2/F3 merges into main** (the board says when): merge main into your branch with `--no-ff`, then finish the docs dr32rev left: in `docs/user/settings.md`'s tabs section, add Text after Punctuation Pauses in its iPhone list, drop Text from "It has no", and drop DR32 from its issues. Type-check, lint, and request one more train over all of DR32's classes. That train is the evidence for READY.
   - The tools tests' shard plan (`test_plan_shards`) had only 7 seconds to spare on dr32rev's tree. If FR53's and DR27's interface tests push it over on the merged tree, say so on the board; don't loosen the plan's budget yourself.
5. `PhoneTextRulesVoiceOverUITests` runs only in a hand-sent run with the probe's key. GitHub's test branch is busy with trains tonight: send no hand-sent run; name the test as left.

## Rules for this branch

- Tonight `make check` runs on this Mac for the release. Your type-checks then wait for the heavy lock; keep reading and writing meanwhile. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start.
- If a type-check says the disk is short, tell the orchestrator on the board; don't delete what isn't yours.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on.
- Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `build/orchestrator/dec11/dr32rev-report.md`, the handoff, and `build/orchestrator/dec11/dr32-report.md`.
- `Scripts/agents/briefs/2026-12-11/dr32.md` and `dr32-review.md`.
- `Issues/DR32.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps (dr32rev's lines, corrected if needed);
- anything left, with any decision of yours marked as yours.
