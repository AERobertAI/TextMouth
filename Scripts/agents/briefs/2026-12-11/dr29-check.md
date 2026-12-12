# dr29check (Opus): check and fix DR29 before its merge

Slug: `dr29check`. Issue: DR29 (assigned to `dr29`; comment only as `dr29check` if you must).
**The branch you check:** `feature/caf-markers`, tip **421e05109**, by dr29 (Sonnet). **Your branch:** `git switch -c feature/caf-markers-check 421e05109`.

## Claims to check

Report: `<main checkout>/build/orchestrator/dec11/dr29-report.md`; brief: `Scripts/agents/briefs/2026-12-11/dr29.md`.
- `CAFMarkerReader` reads a CAF's `desc`, `pakt`, `data`, `mark` and `strg` chunks from its own bytes, bounded by the file's length; a damaged mark chunk or an unwalkable file reads as nothing; a mark chunk over 10,000 markers is treated as damaged; `BigEndianBytes` is shared with the Nero and FLAC cue-sheet readers.
- A CAF book lists its markers as chapters (`FileChapterReaders.bookChapters(ofCAF:)` before AVFoundation, which never opens a CAF there); `AudioMarkerList.read` reads CAFs by hand; the "doesn't read chapter markers back from CAF files" warning and its catalog line are gone (`retired-ids.txt`).
- Tests: `CAFMarkerReaderTests` (new, module and iPhone bundles: damage cases, a file cut at every length), changed `AudioMarkerListTests`, `AudioEditorSavingTests`. Train 1212-0241: its classes 0 failures. dr29 broke nothing on purpose to see a test fail, and could not find per-test lines showing `CAFMarkerReaderTests` ran on the iPhone.

## Your task

1. Review as a checker, ranking findings high, medium or low: the parser's bounds, 64-bit chunk sizes (a chunk size of -1 for an unknown-length `data` chunk), integer overflow, time and memory on a hostile file (no test may trap); the sample-to-time arithmetic with `pakt` (variable frames) and the `desc` sample rate; the shared `BigEndianBytes` against its old users (byte-identical cue-sheet results); the 10,000-marker rule against the old Core Audio path; lean code with sizes in lines.
2. Run break-proofs in a scratch copy (remove the bounds check, the 10,000 rule, the reader's use in `extractChapters`) and confirm the named tests fail for that reason.
3. Confirm from the train's iPhone log that `CAFMarkerReaderTests` ran there (its tests' names in the log), or make it so.
4. Fix every high and medium finding on your branch; fix a small low one or list it.
5. The docs dr29 listed: `docs/user/editing-audio.md` ("Saving and exporting"), `docs/architecture/state/audio-edits.md` (`wave-aiff-caf-markers-labels`), `docs/architecture/shared-helpers-parsers.md` (`BigEndianBytes`).

## Verification, if you change code

`make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`; `make lint-tests`, `make lint-l10n`, `make lint-docs`, the tools tests; one train with dr29's classes and yours (`--areas audio,editor,import,phone`).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work this task to its end at a normal pace); `issuelib show DR29`.

## Report

At most 40 lines: first line, whether you changed code and which files; each finding with its rank, its place, and what you did; the break-proofs; each train's id and exact Executed lines (Mac and iPhone); what you left for the merge.
