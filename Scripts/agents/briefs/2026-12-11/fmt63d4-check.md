# fmt63d4check (Opus): check and fix FMT63 D4 before its merge

Slug: `fmt63d4check`. Issue: FMT63 (assigned to `fmt63d4`; comment only as `fmt63d4check` if you must).

**The branch you check:** `feature/daisy-names-iphone`, tip **87635d9e6**, by fmt63d4, on main b20560bd2. 23 files, +1,048 −303.
**Your branch:** `feature/daisy-names-iphone-check`, made at the tip: `git switch -c feature/daisy-names-iphone-check 87635d9e6`.

## Why this one matters

0.6.7's changelog says the iPhone does not yet name a talking book's chapters at import. Under the user's rule, an iPhone half that is only not built yet holds the next release until it merges. This branch builds it.

## What fmt63d4 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/fmt63d4-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/fmt63d4.md`.
- **Built:** the iPhone's archive import names a talking book's chapters through the Mac's naming code; the import card shows "naming its chapters from the audio" with Cancel; with no speech model on the phone it names nothing, downloads nothing, and logs `CHAPTER_NAMING: skipped`; when TextMouth leaves the screen the naming stops, the book keeps its own names, and VoiceOver hears a closing line as the import ends (a new line in 24 languages, machine translated).
- **Tests:** 35 in the iPhone unit bundle (`ChapterNamingStepTests` new, `ChapterNamingProgressTests`, `ChapterNameRulesTests`, `TranscriptFixtureLookupTests`), all passed on train 1212-0108.
- **The one failure it caused** there, `IOSBranchTests` (shared code named `PhoneLifeCycle`), is fixed by `359835a7f` (`TextMouth/Phone/PhoneChapterNamingLifeCycle.swift`); its train at 87635d9e6 is queued (result in `<main checkout>/build/orchestrator/train/results/fmt63d4.md`).
- **Its break-proofs were by reading only.** It says turning the iPhone's recognizer off again, or removing the hookup call in `PhoneImportCopier`, would fail no test.
- **Not timed:** GitHub's simulator has no recognizer.

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at: Cancel and leaving the screen at every point of the step (before it starts, mid-chapter, after the last); the book's own names kept whole when the naming stops; the model check never starting a download; the closing line said once; the shared code free of iPhone types (`IOSBranchTests`); lean code (duplication, with its size in lines).
2. **Close the test gap fmt63d4 named:** a test that fails if the iPhone's import stops calling the naming step, or if the iPhone's recognizer is turned off again, with a stand-in recognizer if the code allows one (no real model, no sound).
3. **Run the break-proofs** in a scratch copy, one at a time, and confirm each named test fails for that reason.
4. **Wait for fmt63d4's queued train** with one background `python3 -I Scripts/agents/wait-for-result.py --agent fmt63d4`; a failure in its classes is yours to fix; one in another branch's class sharing the train is not: name it and go on.
5. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
6. **The docs** fmt63d4 listed (the release's changelog leans on them): `docs/user/reads-audiobooks.md#a-daisy-audio-book-in-a-zip`, `docs/user/transcribing.md#naming-chapters-at-import` and its `#transcribing-on-iphone` section, `docs/user/import-progress-and-errors.md#what-voiceover-hears`, `docs/architecture/state/imports-daisy.md`, `docs/architecture/state/transcription.md`, `docs/architecture/platforms.md` (the new file), and gap 9 of `research/IPHONE-PARITY-2026-12-11.md`. Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says.

## Verification, if you change code

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, `make typecheck-ios`; `make lint-tests`, `make lint-l10n`, `make lint-docs`, the tools tests.
2. One train with fmt63d4's classes and yours (`--areas import,transcripts,phone`).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too); `issuelib show FMT63`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; the break-proofs' results; each train's id and exact Executed lines (Mac and iPhone); what the iPhone got; what you left for the merge.
