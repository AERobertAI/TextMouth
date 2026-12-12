# fu33check (Opus): check and fix FU33 before its merge

Slug: `fu33check`. Issue: FU33 (assigned to `fu33`; comment only as `fu33check` if you must).

**The branch you check:** `fix/fu33-time-left-speed`, tip **c6a7d5583**, by fu33 (Sonnet), on main d2e73dc7f.
**Your branch:** `fix/fu33-time-left-speed-check`, made at the tip: `git switch -c fix/fu33-time-left-speed-check c6a7d5583`.

## What fu33 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/fu33-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/fu33.md`. 48 files, +575 −181.
- **The rule:** an audiobook's time left uses the speed it will play at: its own speed, else the default audiobook speed; text books are unchanged. `Book.estimatedTimeRemaining(wpm:defaultAudioSpeed:)` reuses `effectiveAudioSpeed(fallback:)`, playback's own rule; the new argument is required, so about 90 test call sites changed mechanically.
- **Callers:** every production caller passes `settingsViewModel.defaultAudioSpeed`: the Library rows and Continue button, the summary bar and its cache, folder facts, Speak Info in the Library and the reader, feed item rows. A row's equality includes the value, so rows redraw when the default changes.
- **The iPhone:** the Library rows, the Continue row and the spoken summary, through a `defaultAudioSpeed` closure on `PhoneLibraryRows`. The iPhone has no Speak Info, and its Book Info shows no time left.
- **Tests:** `AudiobookTimeLeftSpeedTests` (new: 1.5 gives 2400 s for a 3600 s book; a book's own 2.0 wins; a text book ignores it; the summary bar's cached total is figured again), plus `PhoneLibraryRowsTests`, `PhoneRowWordingTests`. fu33 did not break the fix to see a test fail.
- **Train 1212-0108:** no failure in its classes on either app (the train's 5 Mac and 3 iPhone failures were other branches').
- **Not verified:** how the Library window redraws when Settings changes the default.

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at:
   - **one rule:** does any place still figure an audiobook's time left, or its total, without the speed (`grep` for the old signatures and for `duration` arithmetic near "remaining")? Do playback, Speak Info and the rows agree for the same book?
   - **the redraw:** the summary bar's cache and the rows when the default changes, on both apps; a stale total is the bug this issue is about;
   - **the break-proof fu33 skipped:** in a scratch copy, undo the speed in `estimatedTimeRemaining` and confirm the new tests fail for that reason;
   - **the required argument:** keep it, or a default? Say which, with the reason (a forgotten caller must not compile is a good one);
   - **lean code:** duplication and slow algorithms, with their size in lines.
2. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
3. **The docs** fu33 listed: `docs/user/settings.md` (the `settings-audiobooks` section's "Known wrong (FU33)" note, FU33 in its comment line, and its `incomplete` status), `docs/architecture/state/library-index.md` (line 92's citation), `docs/architecture/feeds-interface.md` (line 189) and `docs/architecture/windows.md` (line 127): the new `defaultAudioSpeed:` label. Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says.

## Verification, if you change code

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, and `make typecheck-ios`.
2. One train with fu33's classes and yours (`--areas library,audio,settings,phone`); a failure in another branch's class sharing your train is not yours: name it and go on.
3. The tools tests: `python3 -I -B -m unittest discover -s Scripts/agents/tests`; `make lint-tests`, `make lint-docs`.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show FU33`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; the break-proof's result; each train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
