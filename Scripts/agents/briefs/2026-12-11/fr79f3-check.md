# fr79f3check (Opus): check and fix FR79 F3 before its merge

Slug: `fr79f3check`. Issues: FR79, FU48, FU39 (assigned to `fr79f3`; comment only as `fr79f3check` if you must).

**The branch you check:** `feature/publication-folders-f3`, tip **f92573d8b**, by fr79f3, on main 5d04ebec6. 28 files, +1,652 −172.
**Your branch:** `feature/publication-folders-f3-check`, made at the tip: `git switch -c feature/publication-folders-f3-check f92573d8b`.

## What fr79f3 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/fr79f3-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/fr79f3.md`.
- **F3:** Import Folder… finds each book at the top or up to two folders down and imports them as one batch; a folder that is itself a book is never searched inside; one alert at the end names the folders that held nothing.
- **A book among other files** is refused with Open Book…'s words, before anything is read (question 86); **loose package files** (several .opf, one an EPUB's) are refused once for the folder (question 99, answer a).
- **FU48:** a folder book is held to the 20,000-file and 2 GB limits before it is read; the removal record keeps the book's checksum (a new stored key; `OnDiskContractTests` updated).
- **FU39, partly:** `FolderOfBooksImportTests`, `PublicationFolderTests` and their fixtures are in the iPhone bundle; the FR79 parts of `DAISYPackageImportTests` are not yet.
- **Train 1212-0108:** none of its 8 failures were in its classes. It built no broken version to see a test fail.

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at: the search's depth and its stop at a folder that is a book; symbolic links and loops; the limits checked before anything is read; the duplicate rule with the new checksum key on both rebuild paths; the batch's one alert; lean code (duplication, slow walks of a folder, with their size in lines).
2. **The iPhone's words (the user's parity rule: an iPhone half that is only not built yet holds the release).** The two new refusals name "Import Folder…", a Mac command. Give the iPhone its own words for both, naming what the iPhone's own import is called where a person meets it (read the iPhone's import screens), translated into all 24 languages in your branch (`docs/agents/l10n.md`, `Scripts/l10n/l10n.py`), with a test on each app that its sentence names its own command.
3. **Calibre libraries.** A Calibre library keeps each book in a title folder with a `metadata.opf` (no spine of the book's files) beside the .epub, so F3 takes the folder for an unpacked EPUB and refuses it. Build a made-up Calibre-shaped library in your scratch folder (invented titles; never a real library), and import it on main and on this branch in a test or a probe. If the branch does worse than main, fix it here with fr79f3's recommendation: a package file whose spine lists none of the files present is not a book. If the branch does no worse, list the finding and leave it to the user's answer.
4. **FU39's rest**, if it is small: move the FR79 parts of `DAISYPackageImportTests` into a file the iPhone bundle shares; otherwise list it.
5. **Break-proofs** fr79f3 skipped: in a scratch copy, remove the search, the refusal and the limit check one at a time, and confirm the tests fail for that reason.
6. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it. Docs (`doclib affected`) come after the merge unless you have time left.

## Verification

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, `make typecheck-ios`; `make lint-tests`, `make lint-l10n`, the tools tests.
2. One train with fr79f3's classes and yours (`--areas import,phone`, plus the l10n classes `l10n.py` names); a failure in another branch's class sharing your train is not yours: name it and go on.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking and small fixes are work the user allows after 95% is used too); `issuelib show FR79 FU48 FU39`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; the Calibre comparison's result; the break-proofs; each train's id and exact Executed lines (Mac and iPhone); what the iPhone got, or why not.
