# fr33fr89rev (Fable): make FR33 and FR89's tests compile, review them, fix what you find, and hand off

Slug: `fr33fr89rev`. Issues: FR33 and FR89 (P2, iPhone).
**Your branch:** `git switch -c feature/fr33-fr89-iphone-reread-check 316b27b53`. That is fr33fr89's tip, with main merged.
Merge main into your branch with `--no-ff` again before your train.

## Why

fr33fr89, a Fable builder, gave the iPhone's Book Info Text Encoding (FR89), Braille Code and Braille File Characters (FR33). Both apps now share one model, `BookInfoRereadModel`. Its report is `build/orchestrator/dec11/fr33fr89-report.md` in the main checkout: read it first, including its handoff note.
- **Its tests have never compiled.**
  - The Mac tests compiled once with 2 errors, from a helper named like one the Mac bundle already has. It was renamed, then not compiled again.
  - The iPhone tests never compiled: the heavy lock was stalled on disk.
  - The iPhone app itself type-checked clean.
- **The orchestrator holds its train request until they compile.** A train merges every request into one tree, so one compile failure costs everyone in that train their results.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and an Opus agent waits on GitHub.
- **The user reads braille.** The braille rows matter to them.

## Your task, in this order

1. **Compile first:** `make typecheck-tests`, `make typecheck-ios-tests` and `make typecheck-ios`, until each has 0 errors and 0 warnings.
2. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The Mac stays as it was.** `LibraryBookInfoSheet` changed the owner of its models. The Mac's hosted sheet tests must still describe the Mac's behaviour: `TextEncodingPopUpTests`, `BrailleCodeBookInfoTests` and `BrailleFileCodeBookInfoTests`.
   - **A re-read is whole or not at all.** fr33fr89 says that if iOS ends its background task during a very long read, the book can be left with new text beside its old record.
     Make that impossible: write the new text aside and swap it in at the end, as the Mac's other rewrites do, or prove that the record stays whole. Test it with a re-read stopped half-way.
   - **The reading position, bookmarks and notes** are kept, as on the Mac. Check the two place assertions on the short braille sample ("girl", "boy").
   - **The timed waits** (0.5 s before the alert, 0.6 s before the re-read) are fr33fr89's guesses. Use the app's own settle delay for a closing list (`PhoneListFocus`), or remove the need, and say which.
   - **VoiceOver.** Each row is one element, read as its name and then its value. Focus moves only after the person's own step.
     Keep This Code moves the focus to the Braille Code row because the button disappears: check that the row is the right place.
   - **A Mac-only table.** The row says "“name.ctb”, one of a Mac's own braille tables". Check that wording against FU40's refusal of a Mac-only table, and in all 24 languages.
   - **Sync.** Check the two tests that hand the library another device's choice.
   - **Lean code:** report duplication and slow paths, with sizes.
3. **The docs fr33fr89 left:** the test counts in `docs/developer/testing-iphone.md`.
4. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent fr33fr89rev --branch feature/fr33-fr89-iphone-reread-check --areas braille,reader-text,phone,sheets,web --classes <fr33fr89's classes and yours> --ios-size --note "FR33 and FR89 review"`.
   Then post on the board to the orchestrator that it may drop fr33fr89's held request.
5. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting. A fresh Opus agent then waits for the train and fixes.
   The note gives your branch and tip, the train request, what to watch in its result, and the known risks.
6. **fr33fr89's two questions for the user** stay questions, but check each one's facts.

## Rules for this branch

- **A disk watcher.** When a type-check holds the heavy lock but waits for disk, the orchestrator's watcher now frees the shared type-check work folders, and the line moves again. If yours waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Tonight from 23:00 or 02:00**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
- **dr27check, fr53f23check and fr88** change nearby files (`ScreenOrderUITests.swift`, `project.yml`, `areas.conf`, the String Catalog, Settings). Keep your changes apart from theirs.
- **No test** reaches the network, plays sound, or traps.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on.

## Checks

- the three type-checks above;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr33fr89.md`, fr33fr89's own brief.
- `Issues/FR33.md`, `Issues/FR89.md` and `Issues/B20.md`.
- `docs/user/book-information.md`'s Text Encoding and Braille Code sections.

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps;
- anything left, with any decision of yours marked as yours.
