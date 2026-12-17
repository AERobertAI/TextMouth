# fr86train (Sonnet): take FR86's train to green

Slug: `fr86train`. Issue: FR86 (iPhone), assigned to fr86: comment through the board only.
**Your branch:** in your own worktree, `git switch feature/fr86-iphone-speak-info` (tip `2e4a71d35`, from fr86, the Fable builder, which has stopped). No other agent works on it now.

## Why

fr86 (Fable) built FR86: Speak Info and Speak Full Info on the iPhone, as the last two VoiceOver actions and context-menu items of every Library row, and as the last two items of the reader's Book Actions menu and actions on that button, with the Mac's words. It requested a train without waiting; none of its tests has run yet.
The user's rule (November 28): Fable builds; a fresh agent waits on GitHub and fixes. That is you. Don't rebuild or review the feature: take its train to green.

## Your task, in this order

1. **Read the handoff first:** `build/orchestrator/dec11/fr86-report.md` in the main checkout.
2. **The train.** fr86's request (at 2e4a71d3) rides after the merge gate now running, from about 05:40. Wait for it in the background with `python3 -I -B Scripts/agents/wait-for-result.py --agent fr86 --timeout 300`, run from the main checkout.
3. **Fix every failure** in FR86's classes (`PhoneSpeakInfoTests`, `PhoneSpeakInfoVoiceTests`, `PhoneReaderModelTests`, `PhoneReaderControlsTests`, `SpeakInfoUITests`), each with its cause stated. A failure in another branch's classes in the same train is not yours: name it.
   - The builder expects the literal sentences in `PhoneSpeakInfoTests` and the context-menu order in `SpeakInfoUITests` to be the likeliest failures. A sentence that differs from the Mac's is fixed in the code, never by changing the test to the iPhone's words.
   - A pass on a retry is a flaky test to hunt (the user's rule), not a pass. A timing failure is fixed by waiting on the state, never by a longer sleep.
   - After each fix: the three type-checks clean, then `python3 -I -B Scripts/agents/build-train.py request --agent fr86train --branch feature/fr86-iphone-speak-info --areas phone --classes <the failed classes and their neighbours> --ios-size --note "FR86 train fix"`.
4. **After a green train,** one more train over all of FR86's classes, after merging main with `--no-ff`: that train is the evidence for READY.
5. **Once FR84 is in main** (the board says when), the sentence in `docs/user/reader-on-iphone.md` saying Edit Text… and Edit Manifest… "come last" is no longer true: Speak Info and Speak Full Info are last. Fix it after merging main.

## Rules for this branch

- Type-checks run one at a time under the heavy lock. The disk is tight; if one stalls on disk, say so on the board. Delete nothing that isn't yours.
- When the orchestrator posts a notice asking agents to hold type-checks (for the release's make check), hold until its "make check ended" notice.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for December 11's night; the week reset at 07:00 on December 12).
- The handoff report above, `Scripts/agents/briefs/2026-12-11/fr86.md`, and `Issues/FR86.md`.

## Report

At most 25 lines:
- READY or not, at a named tip;
- each failure, its cause, its fix commit;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- anything left, with any decision of yours marked as yours.
