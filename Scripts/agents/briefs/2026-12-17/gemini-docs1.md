# Docs pass 1: the documentation of December 17's tooling merges (Gemini 4 Neon)

Slug: `gemini-docs1`. No issue: this pass carries the documentation wording that eight merged branches left in their reports.
Branch: `docs/dec17-tooling-merges-gemini`, made for you from local `main`.

This task is the exception to "edit no Markdown" in `common.md` and `outside.md`: here you edit the docs (and one Makefile line), and nothing else.

Each branch below is merged on main. Its builder and checker edited no Markdown; they put the wording in their reports, which sit in the main checkout's `build/orchestrator/dec17/`. You may read exactly the report files named here, and nothing else in that folder. A report's wording is a proposal: **the merged code on main is the truth**, so check every sentence against it before you write it, and correct the wording where the code says otherwise.

## Items (one commit per branch, in this order)

1. **TL41.** `tl41check-report.md`, from its line 33 ("Docs wording"): `orchestrator.md`, `testing-github.md`, `working-with-agents.md`, `testing-tools.md`.
2. **TL65.** `tl65check-report.md`, its "Docs" paragraph (`docs/developer/building.md`, about line 112). Also its finding 2: delete the decoration row of `=` signs under "TextMouth Build System" in the Makefile's help text (about `Makefile:150`), which VoiceOver and a braille display read as a long run of equals signs. `python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_make_default.py` must still pass.
3. **TL08.** `tl08check-report.md`, its "Docs" paragraph, which points to the builder's wording for `testing-github.md` in `tl08-report.md`; and the checker's sentence for `building-ios.md`.
4. **TL67.** `tl67check-report2.md`, its "Docs" paragraph (`docs/developer/heavy-work-lock.md`, about line 32, and `building-ios.md`). The merged type-check now removes its own unused work folders while it holds the lock and waits for disk: check what `Scripts/ios/typecheck.py` and `heavy_lock.py` on main do.
5. **TL63.** `tl63check-report.md`, its "Docs" paragraph (`testing-github.md` "What runs where", and `orchestrator.md`, about line 237). Also board message 8789 (`python3 .claude/skills/agent-bbs/scripts/bbs.py thread 8789`): `testing-github.md` (about line 16) says the push lock is held about 90 seconds at most, but `push()` holds it through the idle wait, up to 140 minutes. Say what the code does.
6. **TL37 and Q66.** `toolstests-report.md`, its "Docs" paragraph: one sentence each in `working-with-agents.md` (the section on the tests of the board and the build train) and `heavy-work-lock.md`.
7. **TL53**, only if `git log main --oneline -20` shows "Merge fix/tl53-record-merge-notes-gemini-check" when you reach it (merge main first). `tl53check-report.md`, its "Docs" paragraph: `orchestrator.md`, about lines 49 and 51. If it hasn't merged, skip this item and say so.

## The writing rules

Read `docs/agents/writing-docs.md` first and follow it: terse, current, plain words, no history ("now", "no longer", "since TL63"), no issue numbers in the prose unless the page already cites them that way. Find each section with the doc library before editing it: `python3 -I -B .claude/skills/doc-library/scripts/doclib.py find <words>`; `show`; `affected`.

Some pages are at their size limit: `orchestrator.md` is at its 40,000 bytes and `testing-github.md` is within a few bytes of its own. Make room by tightening nearby sentences without dropping a fact, and never by moving text to a new page.

## Checks

- `python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main` passes (this is the merge gate's docs lint) and `doclib.py stale` reports 0.
- `doclib.py check` passes, and `python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_make_default.py` passes.
- Markdown only, plus the Makefile row, so no train and no type-check.

## Stop

Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines: per item, the pages and sections changed, any wording you corrected against the code (with the line of code that settled it), and the bytes each limited page has left.
