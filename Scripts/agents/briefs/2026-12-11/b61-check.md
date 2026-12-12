# b61check (Opus): check and fix B61 and FU48 item 3 before their merge

Slug: `b61check`. Issues: B61, FU48 (assigned to `b61`; comment only as `b61check` if you must).
**The branch you check:** `fix/b61-zip64-sizes`, tip **9f058500a**, by b61 (Sonnet). **Your branch:** `git switch -c fix/b61-zip64-sizes-check 9f058500a`.

## Claims to check

Report: `<main checkout>/build/orchestrator/dec11/b61-report.md`; brief: `Scripts/agents/briefs/2026-12-11/b61.md`.
- `ArchiveFileProvider.byteCount(of:)` clamps a ZIP64 size of 2^63 or more (`Int64(clamping:)`), so the entry counts as over every limit and is refused as damaged; `DAISYFileProvider.totalByteCount(of:)` sums with `clampedPlus` for BARD and eBraille (refused as `fileTooLarge` at the 32 MB braille limit).
- FU48 item 3: `PageImageArchive.contents(of:)` hears Cancel every 1,024 entries; `DOCXSections.read` no longer swallows `ImportCancelled` (`try?` removed; the converter's init throws); one `stopIfCancelled` in `DOCXSAXParser`.
- Tests: `ZIP64SizeTests` (new; overflow cases GitHub-only), `BardBrailleTests`, `EBrailleReaderTests`, `PageImageArchiveTests`, `OwnReaderCancellationTests`. b61 broke nothing on purpose to see a test fail.
- Train 1212-0241: its classes 0 failures (Mac "Executed 6991 tests, with 19 tests skipped and 2 failures", iPhone 4006/10/1; the failures were dr13's).

## Your task

1. Review as a checker, ranking findings high, medium or low: every other place that turns an archive's recorded size into `Int` or `Int64` or adds sizes (`grep` the readers for `Int(` and `Int64(` on sizes and for `+` on byte counts); the `try?` removal's effect on every caller of the converter (a caller that swallowed a damaged-file error before must not now crash or show a raw error); Cancel heard within a bounded time in both passes; lean code with sizes in lines.
2. Run the break-proofs b61 skipped, in a scratch copy: remove the clamp, the helper, each Cancel check; confirm the named tests fail for that reason (an overflow trap is a failure on GitHub only: send nothing that traps on this Mac).
3. Fix every high and medium finding on your branch; fix a small low one or list it.
4. The docs b61 listed: `docs/architecture/shared-helpers.md` (PackageGuard: `totalByteCount(of:)`, the clamped size), `docs/user/import-progress-and-errors.md` ("A book package that is too large"), and the DOCX and comic reader pages (Cancel heard in the sections pass and the entry listing).

## Verification, if you change code

`make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`; `make lint-tests`, `make lint-docs`, the tools tests; one train with b61's classes and yours (`--areas import,braille,readers`).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work this task to its end at a normal pace); `issuelib show B61 FU48`.

## Report

At most 40 lines: first line, whether you changed code and which files; each finding with its rank, its place, and what you did; the break-proofs; each train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
