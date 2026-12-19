# TL20: the language-wave scripts in the repository, with tests (GPT-6.3 Astra)

Slug: `astra-tl20`. Issue: TL20 (`issuelib show TL20`), assigned to you.
Branch: `fix/tl20-l10n-wave-scripts-astra`, made for you from local `main`.

Adding a language at scale follows the checklist in `docs/developer/translation.md` ("Translation at scale", steps 1-10), but its steps ran on orchestrator scripts kept outside the repository. Seven of them are in `build/orchestrator/dec17/tl20-sources/` in the main checkout (you may read that folder; nothing else under `build/`): `check_lang_branch.py` (step 7), `merge_wave.py`, `merge_consistency.py` (step 8), `fit_glossary_changes.py` (step 10), `review_dump.py`, `review_batch.py`, `merge_review.py` (the reviews). The partition (step 2) was never a script.

## Items (one commit each, with its tests)

1. **One new module, `Scripts/l10n/wave.py`,** with a subcommand for each script's job, built on what `catalog.py`, `glossary.py`, `ids.py` and `l10n.py` already offer (import them; copy no helper). Change nothing in `glossary.py` or in `l10n.py`'s checks: another branch changes `glossary.py` tonight.
2. **No Mac path and no model's name.** Find the repository from the script's own place; worktrees, branches and languages come from arguments. A commit message the tool writes takes its trailer from the caller (an option), never a fixed one.
3. **`partition`,** new, as step 2 says: the IDs a language still lacks, split by area of the app into disjoint ID files of a size given (650 to 750 by default), using the area classification `scan.py` already has if it fits. Two files never share an ID, and their union is every missing ID.
4. **Tests** in `Scripts/l10n/tests/test_wave.py`, each on a small catalog and glossary made in a temporary folder (and a temporary git repository where a command merges): never the real catalog or glossary, and never a real merge of the main checkout.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL20`; `docs/developer/translation.md`'s "Translation at scale" and "Adding a language"; `Scripts/l10n/l10n.py` and its tests; the seven sources.

## Stop

Python only, so no train and no type-check. Run `python3 -I -B -m unittest discover -s Scripts/l10n/tests` and the tools tests (`python3 -I -B -m unittest discover -s Scripts/agents/tests`) directly, never under `run_locked.py`, and `make lint-tests`. Merge main with `--no-ff`. Report as `common.md` and `outside.md` say, at most 40 lines, with the wording for translation.md's checklist (each step naming its command; edit no Markdown).
