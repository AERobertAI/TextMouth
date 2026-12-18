# TL21: a do-not-translate name may carry its language's ending (Gemini 4 Neon)

Slug: `gemini-tl21`. Issue: TL21 (`issuelib show TL21`), assigned to you.
Branch: `fix/tl21-name-endings-gemini`, made for you from local `main`.

`Scripts/l10n/glossary.py` finds a do-not-translate name ("Mac", "TextMouth", "VoiceOver") only as a whole word (`_word_pattern`), so `l10n.py apply` refuses a translation that gives the name the ending its language needs: Polish "Macu", Swedish "Macen", Finnish "Macissa", Hungarian "Macen", Czech "Macu", or a plural "TextMouths". Translators wrote around it ("komputer Mac", "Mac-datorn").

## Items (one commit each, with its tests)

1. **The name with an ending counts as the name** in the languages that inflect names, decided in one place (the language's own setting beside `PLURAL_CATEGORIES` in `Scripts/l10n/catalog.py`, or the glossary's, whichever already holds per-language rules): the name followed directly by letters, or by a hyphen or a colon and letters where the language writes it so. Every check that looks for a name (`names_in`, `missing_names`, `mask_names`, `nothing_to_translate`) uses the same rule: change `_word_pattern`'s use in one place, not four.
2. **Nothing else loosens.** English and the languages without such endings keep whole words. A different name that merely starts with a name's letters ("Macintosh" for "Mac") still counts as missing in every language. A term inside a name with an ending is still never matched as a term.
3. **Tests** in `Scripts/l10n/tests/test_glossary.py`: for each inflecting language among the catalog's 25, a real ending accepted; for English, the same text refused; "Macintosh" refused everywhere; each test failing with its fix undone (say how you checked).
4. **List, don't change, the workarounds:** search the catalog for translations that wrote around a name (such as "komputer Mac" or "Mac-datorn") and put the list in your report. Change no translation.

## Neighbours

`astra-tl20` adds `Scripts/l10n/wave.py` tonight on another branch; change nothing there.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL21`; `docs/developer/translation.md` and `translation-languages.md` (the languages' rules); `Scripts/l10n/glossary.py`, `catalog.py` and their tests.

## Stop

Python only, so no train and no type-check. Run `python3 -I -B -m unittest discover -s Scripts/l10n/tests` and the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`) directly, never under `run_locked.py`; `make lint-tests`; `python3 -I -B Scripts/l10n/l10n.py check` must still pass on the real catalog (read only). Merge main with `--no-ff`. Report as `common.md` and `outside.md` say, at most 40 lines, with any documentation wording (edit no Markdown).
