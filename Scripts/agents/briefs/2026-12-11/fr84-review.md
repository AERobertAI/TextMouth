# fr84rev (Fable): review the iPhone's editor (FR84), fix what you find, and hand off

Slug: `fr84rev`. Issue: FR84 (iPhone).
**Your branch:** `git switch -c feature/fr84-iphone-editor-check ca831e70d`. That is fr84's tip, with main merged.

## Why

fr84, a Fable builder, gave the iPhone one editor screen, shared by Edit Text…, Edit Manifest… and Edit Interface Text…, where the Mac opens each file in another app.
Its report is `build/orchestrator/dec11/fr84-report.md` in the main checkout: read it first, including its handoff note.
- **The three type-checks were clean**, but no test has run, and the tools tests were run again for one file only.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and another agent waits on GitHub.
- **The user reads and writes with VoiceOver and a braille display.**

## Your task, in this order

1. **Build on DR27 first.** fr84's tip conflicts with dr27check's branch (`feature/dr27-iphone-transcribe-check`) in `PhoneLibraryOffer.swift`, `PhoneLibraryRows.swift`, `PhoneRootView.swift`, `TextMouthAppDelegate.swift` and `PhoneLibraryView.swift`.
   - DR27 is near ready and merges into main first, and a transcribed audiobook's Library row offers Edit Text… only once DR27 is in.
   - So merge dr27check's current tip into your branch with `--no-ff` and resolve, keeping both sides' lines. Then the trains meet DR27 before you and merge you cleanly, and FR84 merges right after DR27.
   - Tell dr27check on the board which of its commits you merged. Merge its later commits too before your train.
2. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The Mac stays as it was.** fr84 moved Edit Text's rule and baseline into shared code (`6c7fc4232`, the Mac's `BookTextEditor` forwards) and added `InterfaceTextOverrides.saveEdited` (`122d47ee8`). Prove the Mac's three edits behave as before.
   - **The size limit is a guess.** `PhoneFileEditorLimits` has an 8 MB limit and TextKit 2, both fr84's guesses. Under the user's rule, a limit comes from a measurement. Make sure `PhoneFileEditorMemoryTests` measures what the limit protects: the peak while opening, editing and saving texts up to and past the limit. The agent after you sets the limit from its `PHONE_EDITOR_PEAK` lines.
   - **An edit lost when iOS ends the app.** fr84 keeps no draft. Someone editing a book's text by braille display for half an hour loses it all if iOS ends TextMouth in the background. Decide what protects that work (a draft kept and offered back, or another way) and build it, or say why not.
   - **A new announcement.** fr84 made the iPhone say "Manifest updated" when a manifest edited on another device arrives by sync. An announcement not caused by the listener's own step can break into what VoiceOver is reading. Do what the Mac does in the same case, and say what that is.
   - **VoiceOver.** The editor's controls, its order, and a refused save's reason said once. fr84 left the screen without an accessibility audit and with no interface test that saves: add both.
   - **The tools tests**, all of them.
   - **Lean code:** report duplication and slow paths, with sizes.
3. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent fr84rev --branch feature/fr84-iphone-editor-check --areas phone,reader-text,settings,transcripts --classes <fr84's classes and yours> --ios-size --note "FR84 review, on DR27"`. Check the area names in `Scripts/test/areas.conf`.
4. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting.
   The note gives your branch and tip, which DR27 commit you are on, the train request, what to watch in its result (above all the memory lines), and the known risks.
5. **fr84's three questions for the user** stay questions, but check each one's facts.

## Rules for this branch

- **A disk watcher.** When a type-check holds the heavy lock but waits for disk, the orchestrator's watcher frees the shared type-check work folders, and the line moves again. If yours waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Tonight**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
- **No test** reaches the network, plays sound, or traps.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr84.md`, fr84's own brief.
- `Issues/FR84.md`.

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps, and why the iPhone has no Edit Text With…;
- anything left, with any decision of yours marked as yours.
