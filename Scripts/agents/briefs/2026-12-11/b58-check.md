# b58check (Opus): check and fix B58 before its merge

Slug: `b58check`. Issue: B58 (assigned to `b58`; comment only as `b58check` if you must).

**The branch you check:** `fix/b58-current-location`, tip **1ad6b1058**, by b58, on main d2e73dc7f.
**Your branch:** `fix/b58-current-location-check`, made at the tip: `git switch -c fix/b58-current-location-check 1ad6b1058`.

## What b58 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/b58-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/b58.md`.
- **The cause:** on the iPhone, VoiceOver said "Current location" every few seconds while a book played in Formatted Text, because the page's current-location mark moved with the speech. Hand-sent VoiceOver run 48923661547 (main with the mark removed) never said it.
- **The fix, answer a of question 83, shared by both apps** (`315cd9bbc`, `ea9db26f0`): the page marks the spoken paragraph only while the book is paused or stopped; a book that Where Am I? paused mid-play counts as playing; the mark goes at Play; the highlights are unchanged.
- **Tests:** four new Mac tests of the page and the rule; a new iPhone VoiceOver pause test and stricter checks in the existing ones (`ab6c21f92`); a fix for an async test that waited on the run loop (`e9490ead6`, B22's rule); VoiceOver run 48932039809 passed all 5; break-proof run 48939988899 failed exactly the 4 new Mac tests.
- **Test times** (`623187ebf`): two interface classes added to `Scripts/agents/ios-class-times.json` so the full suite's iPhone shards keep 5 minutes to spare; it says `class_times.py` drops any class under 0.5 seconds and the planner then counts an interface class at 25 seconds a test.
- **Its last train** is queued (result in `<main checkout>/build/orchestrator/train/results/b58.md`). It left train 1212-0108 because it conflicts with `feature/formatted-text-p5` (FR78 phase 5, not merged) in `TextMouth/Views/Reader/FormattedTextScript.swift`; it merges cleanly onto main.

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at:
   - **the rule's states:** stopped, paused, playing, Where Am I?'s hold, a chapter change, the end of the book, a seek while paused, a window reopened on a paused book; does the mark ever stay through Play, or go missing at Pause?
   - **the script and the coordinator:** every call site of the changed `show` and `paint`; one source of truth for "paused" on both apps;
   - **the tests:** do the four new Mac tests fail without the fix for the reason they name? Are the VoiceOver tests' waits for events, not only time?
   - **`class_times.py`'s 0.5-second floor:** a real bug in the shard planner (file it in your report with a fix's size), or intended?
   - **lean code:** duplication and slow algorithms, with their size in lines.
2. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
3. **Wait for b58's queued train** with one background `python3 -I Scripts/agents/wait-for-result.py --agent b58`, and read the whole result. A failure in b58's classes is yours to fix; one in another branch's class sharing the train is not: name it and go on.
4. **The docs** b58 listed: `docs/architecture/formatted-text.md` ("Following the speech"), `docs/developer/testing-voiceover.md` (the pause test; the B58 note is history now), `docs/user/reader-on-iphone.md` (once at each Pause, not every paragraph), `docs/developer/testing-formatted-text.md` (the new tests; async tests never wait on the run loop). Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says.
5. **The clash with phase 5:** with `git merge-tree --write-tree fix/b58-current-location-check feature/formatted-text-p5`, measure the conflict in `FormattedTextScript.swift` and describe in your report how to keep both sides (phase 5's agent, `fr78p5int`, resolves it if B58 merges first).

## Verification, if you change code

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, and `make typecheck-ios`.
2. One train with b58's classes and yours (`--areas formatted`); if you change what VoiceOver hears, one hand-sent VoiceOver run of `FormattedTextVoiceOverUITests` as b58 sent them (`Scripts/agents/github_run.py`, `"voiceover_probe": true`), only on GitHub.
3. The tools tests: `python3 -I -B -m unittest discover -s Scripts/agents/tests`; `make lint-tests`, `make lint-docs`.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show B58`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; each train's id and exact Executed lines (Mac and iPhone); the clash's size and how to keep both sides; what you left for the merge.
