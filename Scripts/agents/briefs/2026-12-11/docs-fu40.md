# docsfu40 (Sonnet): FU40's docs, and room on the iPhone testing page

Slug: `docsfu40`. Markdown only; no issue of your own (FU40 closed at its merge, b7873a925).
**Your branch:** `git switch -c docs/fu40-iphone-shared f300024de` (main after this morning's merges).

## Why

FU40 merged this morning: the eBraille tests now run on the iPhone, and `EBrailleMacTableRefusalTests` (4 tests, iPhone only) tests its refusal of a Mac-only braille table. Its builder listed the docs; no checker wrote them.
`doclib check` names two sections that still call FU40 open, and `docs/developer/testing-iphone.md` is at 39,966 bytes, under the docs lint's 40,000-byte page limit by too little to take FU40's lines.

## Your task

1. **Move "Mac tests the iPhone shares"** (about 7.5 KB, marker `mac-tests-iphone-shares`) out of `docs/developer/testing-iphone.md` into a page of its own, `docs/developer/testing-iphone-shared.md`, with the same marker id and words.
   - Prove the move with `doclib split-check main:docs/developer/testing-iphone.md docs/developer/testing-iphone.md,docs/developer/testing-iphone-shared.md` before any other change to either page.
   - The old page keeps one line in its place that names the new page and says what it holds.
   - Update every link and mention of the section on other pages (`grep -rn "Mac tests the iPhone shares" docs AGENTS.md README.md ARCHITECTURE.md`; three pages today: `testing-libraries.md`, `testing-goldens.md`, and the old page itself), and list the new page wherever the testing pages are listed.
2. **FU40's lines on the new page:** the eBraille classes the iPhone shares (`EBrailleImportTests`, `EBraillePackageTests`, `EBrailleReaderTests`, `EBrailleTableChoiceTests`, with `EBrailleFixtures`, `DAISYPackageFixtures`, and `PublicationFolderFixtures`), and the iPhone's own `EBrailleMacTableRefusalTests`: an eBraille book that names no braille system, read with a table only the Mac ships, is refused in the iPhone's words and leaves nothing in the library; a book that names its own system is read whatever the setting; a Mac table whose file the iPhone's pack has reads as the pack's table. Read the test file for the facts; FU40's report is `<main checkout>/build/orchestrator/dec11/fu40-report.md`.
3. **The two sections `doclib check` names:**
   - `docs/architecture/platforms.md`, "Where the iPhone differs": "Folder import has no iPhone tests (FU39), nor eBraille but for one (FU40)." is no longer true for eBraille; drop FU40 from its marker's `issues` (keep `status: incomplete` while QN01 and FU39 are open).
   - `docs/architecture/state/imports-ebraille.md`, "The eBraille reader": "The iPhone's refusal of a Mac-only table is tested only on GitHub (FU40)." becomes what tests it now; drop FU40 from its marker's `issues`.

## Checks

`python3 -I -B .claude/skills/doc-library/scripts/doclib.py lint --against main` (no page worse), `doclib check` (FU40 named nowhere), `doclib stale` (0), `make lint-docs`, and `python3 -I -B Scripts/agents/scrub-mac-paths.py --check docs`. No train: Markdown only.

## Read first

`AGENTS.md`; `docs/agents/writing-docs.md` (the rules every page follows); `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work at a normal pace); `.claude/skills/doc-library/SKILL.md`.

## Report

At most 20 lines: the commits; the split-check's result; each page changed and the size of the two testing pages; the checks' results; anything you left.
