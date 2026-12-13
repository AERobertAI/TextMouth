# fr88rev (Fable): review the iPhone's listening flow (FR88 and FU08), fix what you find, and hand off

Slug: `fr88rev`. Issues: FR88 and FU08 (iPhone).
**Your branch:** `git switch -c feature/fr88-iphone-listening-flow-check 3748f82b4`. That is fr88's tip, with main merged.
Merge main into your branch with `--no-ff` again before your train.

## Why

fr88, a Fable builder, gave the iPhone's listening flow three pieces:
- a book opened from the Reading List goes through the Mac's `ReadingListOpenRequests`, so the list's choices act, with a "Reading List Options" sheet;
- "Previous in Folder", "Next in Folder", "Previous in Reading List" and "Next in Reading List" in the reader, which switch books in place;
- the Reading List's Keep switch in Settings, Sync (FU08).
Its report is `build/orchestrator/dec11/fr88-report.md` in the main checkout: read it first, including its handoff note.
- **The three type-checks were clean.** Its train is requested (`fr88`, at 3748f82b, queued at 21:07); the result goes to `build/orchestrator/train/results/fr88.md`. Read it if it has come by the time you finish, but never wait for it.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and another agent waits on GitHub.
- **The user listens with VoiceOver.** Moving from book to book without looking is what this is for.

## Your task, in this order

1. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The Mac stays as it was.** `.openBookWindow` now carries the book moved from in its `userInfo`, which the Mac's router ignores. Prove that the Mac's routing and its Next and Previous in Folder are unchanged.
   - **The book left.** It is saved and closed, and the next opens in place.
     Check this with an audiobook that is playing, a text book being spoken, a paused book, and the sleep timer running, against what the Mac does in each case (`reader-book-end.md`). Nothing may play over the next book, and nothing may be lost from the book left.
   - **VoiceOver.** Each button is one element. "Starting: …" or "Opening: …" is said once, and at a folder's or the list's end VoiceOver hears why nothing moved. Focus stays on the button the person pressed.
     The four buttons' order sits after Book Actions, and they work under the largest text sizes.
   - **The Reading List Options sheet** has the Mac's words and its three When a book ends choices and two switches, and each choice acts.
   - **"Open the next book in"**, a feed's or folder's choice, has no effect on the iPhone, which has one reader's screen. The docs must say why, under the user's parity rule.
   - **Timing.** `PhoneListeningFlowTests` waits up to 30 seconds. Make tests wait on what they wait for, not on time: under the user's rule, a test that passes only on a retry is a bug.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **The docs fr88 left:** `docs/architecture/platforms-phone-reader.md` and `platforms-phone-interface.md` (the reader's rows, and the session's move in place). Run `doclib affected`.
   Translate every new or changed interface line into all 24 languages.
3. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent fr88rev --branch feature/fr88-iphone-listening-flow-check --areas reading-list,playback-end,sync,phone --classes <fr88's classes and yours> --ios-size --note "FR88 and FU08 review"`.
4. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting. Another agent then waits for the train and fixes.
   The note gives your branch and tip, the train request, what to watch in its result (fr88's own result too, if it came), and the known risks.
5. **fr88's three questions for the user** stay questions, but check each one's facts. Find the spec the audit quotes ("two more buttons in the reader"), and say what it says.

## Rules for this branch

- **A disk watcher.** When a type-check holds the heavy lock but waits for disk, the orchestrator's watcher frees the shared type-check work folders, and the line moves again. If yours waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Tonight from 23:00 or 02:00**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
- **Nearby branches.** dr27check, fr53f23check and fr33fr89rev change nearby files (`ScreenOrderUITests.swift`, `project.yml`, `areas.conf`, the String Catalog, Settings). Keep your changes apart from theirs.
- **No test** reaches the network, plays sound, or traps.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr88.md`, fr88's own brief.
- `Issues/FR88.md` and `Issues/FU08.md`.
- `docs/user/reader-book-end.md` and `docs/user/library-window.md`.

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps, and why the iPhone lacks "Open the next book in";
- anything left, with any decision of yours marked as yours.
