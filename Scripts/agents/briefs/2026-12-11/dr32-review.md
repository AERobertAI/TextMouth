# dr32rev (Fable): review the iPhone's text rules (DR32), fix what you find, and hand off

Slug: `dr32rev`. Issue: DR32 (iPhone).
**Your branch:** `git switch -c feature/dr32-iphone-text-rules-check 1a78cf4fd`. That is dr32's tip, with main merged.
Merge main into your branch with `--no-ff` again before your train.

## Why

dr32, a Fable builder, gave the iPhone the Mac's Text tab: a Text row in Settings opening the text rules (add, change, delete, switch off, Move Up and Move Down), Repeated Symbols, Import Rules… and Export Rules… for a .pls lexicon through the Files app, Reset to Defaults, and a .pls added as a book refused with where to import it.
Its report is `build/orchestrator/dec11/dr32-report.md` in the main checkout: read it first, including its handoff note.
- **The three type-checks were clean.** Its train is requested (`dr32`, at 1a78cf4f, queued at 22:10). It will be left out of the next train for its conflicts with fr53f23check (below), so expect no result from it; never wait for one.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and another agent waits on GitHub.
- **The user listens with VoiceOver.** Reading and changing a list of rules without looking is what this is for.

## Your task, in this order

1. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The Mac stays as it was.** dr32 moved the rule editor's checks, a rule's summary and the lexicon's file steps into shared code (`fa74f4672`) and changed the .pls refusal (`650ef062e`). Prove that the Mac's Text tab, its words, and what the Mac does with a .pls file are unchanged.
   - **Where the iPhone keeps its rules.** Text rules stay on each device (`docs/user/syncing-your-library.md`). Check that the iPhone's rules file is outside the synced library, so an edit never travels or conflicts by sync.
   - **The Files app.** A picked file is read off the main thread with the security-scoped access a Files app file needs, including a file in iCloud Drive that isn't downloaded yet. The 5000-rule and 8 MB limits hold, and a damaged file gets the Mac's "Import Failed" words.
   - **VoiceOver.** Each rule is one button whose label says the whole rule; its actions (Disable or Enable, Move Up, Move Down, Delete) say what they did, once. dr32 lists four things it couldn't verify: focus after an alert or the Files app closes, the spoken count over that focus return, focus after Move Up or Move Down, and dragging beside the long-press menu. Reason each out from the code and Apple's documentation, and cover what a test on GitHub's simulator can cover.
   - **Repeated Symbols' threshold.** dr32 made it a stepper with no number field. The user's own rule is one control per setting; where a slider and a stepper did the same thing, the user kept the slider. Match the Mac's control, under that rule.
   - **Timing.** Tests wait on what they wait for, not on time: under the user's rule, a test that passes only on a retry is a bug.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **The conflicts with nearby branches.** By `git merge-tree`, dr32's tip conflicts with fr53f23check (`c643cab38`) in `PhoneSettingsModelTests.swift`, `ScreenOrderUITests.swift` and `docs/user/settings.md`, and with dr27check (`8de0eb5da`) in `project.yml`.
   - FR53 F2/F3 and DR27 merge into main before DR32. Move what you can apart now, as fr88rev moved FR88's interface test into a file of its own, without bending where the Text section sits for the person using it.
   - Say in your handoff what still conflicts. The agent after you merges main once those two are in, and keeps both sides.
3. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent dr32rev --branch feature/dr32-iphone-text-rules-check --areas speech,settings,phone,import --classes <dr32's classes and yours> --ios-size --note "DR32 review"`.
4. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting. Another agent then waits for the train and fixes.
   The note gives your branch and tip, the train request, what to watch in its result, what still conflicts, and the known risks.
5. **dr32's three questions for the user** stay questions, but check each one's facts.

## Rules for this branch

- **A disk watcher.** When a type-check holds the heavy lock but waits for disk, the orchestrator's watcher frees the shared type-check work folders, and the line moves again. If yours waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Tonight from about 23:00 or 02:00**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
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
- `Scripts/agents/briefs/2026-12-11/dr32.md`, dr32's own brief.
- `Issues/DR32.md`.
- `docs/user/settings.md`: "Repeated Symbols", "Import and export rules as a pronunciation lexicon" and "Reset the text rules".

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
