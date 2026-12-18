# Docs pass 2: the documentation of TL20, TL71 and TL21 (Gemini 4 Neon)

Slug: `gemini-docs2`. No issue: this pass carries the documentation wording that three merged branches left in their reports.
Branch: `docs/dec17-merges-2-gemini`, made for you from local `main`.

This task is the exception to "edit no Markdown" in `common.md` and `outside.md`: here you edit the docs, and nothing else.

Each branch below is merged on main. Its builder and checker edited no Markdown; they put the wording in their reports, which sit in the main checkout's `build/orchestrator/dec17/`. You may read exactly the report files named here, and nothing else in that folder. A report's wording is a proposal: **the merged code on main is the truth**, so check every sentence against it before you write it, and correct the wording where the code says otherwise. Where the builder's and the checker's wording differ, the checker's is the later one.

## Items (one commit per branch, in this order)

1. **TL20, the language-wave scripts** (`Scripts/l10n/wave.py`). The builder's wording is in `astra-tl20-report.md` from its line 26 ("Documentation for docs/developer/translation.md"); the checker's corrections are in `tl20check-report.md` from its line 35 ("Translating at scale"). Also: `doclib.py check` reports that `translation.md`'s section "What adding a language still does by hand" (`translation-adding-by-hand`) still cites TL20, which is done. Update that section to what the scripts now do, and drop TL20 from its `issues:` (and its `status:` too, if no other open issue is left there).
2. **TL71 and TL48, the test tools read every try.** `tl71check-report.md` from its line 27 gives the corrected sentences for `docs/developer/testing-github.md`, "Flaky or unexplained on the runner", in full; `tl71-report.md` from its line 19 is the builder's first wording. `testing-github.md` is within a few bytes of its size limit: the new sentences replace old ones, and you tighten nearby sentences without dropping a fact if they don't fit.
3. **TL21, a name may carry its language's ending.** `tl21check-report.md` from its line 66 ("Docs") is the corrected wording for `docs/developer/translation.md` (`translation-rules`) and `docs/developer/translation-languages.md` (the Polish, Swedish, and Turkish sections); `gemini-tl21-report.md` from its line 28 is your own first wording, which the checker corrected (the hyphen, colon, and apostrophe forms were always accepted, so they aren't new). The Polish and Swedish sections carry `status: incomplete; issues: TL21`: point both at FU66, the language pass that rewrites their old workaround strings, in place of TL21. In the same page, the line that says "TextMouths" was refused (about line 172) is wrong, since a plural s always passed: correct it.

## The writing rules

Read `docs/agents/writing-docs.md` first and follow it: terse, current, plain words, no history ("now", "no longer", "since TL21"), no issue numbers in the prose unless the page already cites them that way. Find each section with the doc library before editing it: `python3 -I -B .claude/skills/doc-library/scripts/doclib.py find <words>`; `show`; `affected`.

## Checks

- `python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main` passes (the merge gate's docs lint), `doclib.py stale` reports 0, and `doclib.py check` reports no problem in a section you touched.
- `python3 -I -B -m unittest discover -s Scripts/l10n/tests -p 'test_docs*.py'` passes if such tests exist (`ls Scripts/l10n/tests`).
- Markdown only, so no train and no type-check.

## Stop

Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines: per item, the pages and sections changed, any wording you corrected against the code (with the line of code that settled it), and the bytes each limited page has left.
