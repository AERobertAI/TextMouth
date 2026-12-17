# TL65: a plain `make` lists the targets and builds nothing (GPT-6.3 Astra)

Slug: `astra-tl65`. Issue: TL65 (`issuelib show TL65`), assigned to you.
Branch: `fix/tl65-make-lists-targets-astra`, made for you from local `main`.

The Makefile's first rule is `all: build` (about line 141), so a plain `make` starts a local Release build with no lock. On December 12 an agent's command lost its target's name and did exactly that. The user decided on December 17: "I guess for now change MAKE to just list targets, yes."

## Items (one commit each, with its test)

1. **The default goal is `help`.** `.DEFAULT_GOAL := help`, with a comment naming TL65 and the user's decision. `make build`, `make install`, `make all` and every other named target behave exactly as today. The help text's first lines say that `make` alone only lists the targets and that `make build` builds the app.
2. **Nothing relies on a plain `make`.** Look for callers in `Scripts/`, `.github/`, the Makefile itself, and the docs; the orchestrator found none in code, so report the docs lines that say `make` alone builds, as wording for the docs pass.
3. **A test that can never build.** In `Scripts/agents/tests/`, prove that the default goal is `help` without ever running `make` with no target, or with `-n` (a dry run still runs recipe lines that call `$(MAKE)`). Reading the Makefile's text works, and so does `make -p -q -f Makefile help` (question mode runs no recipe of `help`'s, which calls no `$(MAKE)`): check which fits, and that the test fails with your change undone.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show TL65`; the Makefile's top 160 lines; one test file in `Scripts/agents/tests/` for the style.

## Stop

No Swift, so no train and no type-check. Never run `make` with no target, `make build`, `make all`, `make run`, `make open`, `make install` or `make release`: `make help` and `make lint-tests` are the only make commands you need. Run `python3 -I -B -m unittest discover -s Scripts/agents/tests` (about 15 minutes; give its counts; never under `run_locked.py`) and your file alone, and `Scripts/check-selftest.sh`. Merge main with `--no-ff` before your report. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown).
