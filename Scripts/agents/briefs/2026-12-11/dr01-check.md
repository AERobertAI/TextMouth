# dr01check (Opus): check DR01, take over its train, and fix what fails

Slug: `dr01check`. Issue: DR01 (P1, iPhone).
**Your branch:** `git switch -c feature/dr01-iphone-search-check 7fa3fac1f` (dr01's tip of `feature/dr01-iphone-search`, with main 0b70dd6df merged).
Merge main into your branch with `--no-ff` before your own train. DR01 merges after 0.6.8, which goes out tonight.

## Why

dr01, a Fable builder, gave the iPhone Search Library and Match Case in its Search in Book. Its report is `build/orchestrator/dec11/dr01-report.md` in the main checkout: read it first, including its handoff note.
- **Built and type-checked, but no test has run yet.** Its train request (`dr01`, at 7fa3fac1, areas reader-text and phone, 303 classes, `--ios-size`) rides the train after FU54's merge gate. That train starts about 18:45 and reports about 20:15 (my estimates), in `build/orchestrator/train/results/dr01.md`.
- **The user is blind.** What VoiceOver says, its order and its focus are the design.

## Your task

1. **Review DR01 as a checker while its train runs**, and fix what you find, each fix with a test that fails without it:
   - **Sharing.** The iPhone uses the Mac's model, engine, limits, rotors and words, and nothing that could be shared was copied.
   - **VoiceOver.** The screen's order, each element's label, and the count said once when a search ends.
     Focus moves only in the four cases dr01 lists, each after the person's own step. A focus move without the person's step is a bug.
   - **Opening a result.** A match opens the reader at the match, Back returns to the row, and a search stops when its screen goes.
   - **Memory and time.** The 16 MB parse limit, preparation only while the screen is open, and `PhoneLibrarySearchMemoryTests`' two bounds: one derived, one a guess dr01 labels as such. Replace a guess with a measurement where the train gives one.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **dr01's train.** When its result comes, fix every failure on your branch.
   dr01 names the likely ones: `LibrarySearchUITests` (order, audit, keyboard), the exact words in `PhoneLibrarySearchTests`, and `LibraryUITests` and `ScreenOrderUITests` with the new navigation-bar button.
3. **Your own train:** `python3 -I Scripts/agents/build-train.py request --agent dr01check --branch feature/dr01-iphone-search-check --areas reader-text,phone --classes <dr01's classes and yours> --ios-size --note "DR01 check"`. Wait for it with `Scripts/agents/wait_train.py`, fix, and report its exact Executed lines.
4. **dr01's three questions for the user** stay questions, but check each one's facts:
   - the button's place;
   - the keyboard's Search key;
   - preparing after launch.

## Rules for this branch

- Tonight from about 22:45, `make check` runs on this Mac for the release. Your type-checks then wait for the heavy lock: keep reading and writing meanwhile.
- The disk was short today (9.8 GB free at 17:30, freed to 13 GB). If a type-check says the disk is short, tell the orchestrator on the board; don't delete what isn't yours.
- No test plays sound on this Mac, and the hosted suite never runs here. Nothing on this Mac starts an iPhone simulator or turns VoiceOver on.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/dr01.md`, dr01's own brief.
- `Issues/DR01.md`.
- `research/LIBRARY-SEARCH-RESEARCH-2026-11-13.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each finding, with its severity, its fix commit, and the test that proves it;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
