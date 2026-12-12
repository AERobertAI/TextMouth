# dr13check (Opus): check and fix DR13 and R30 before their merge

Slug: `dr13check`. Issues: DR13, R30 (assigned to `dr13`; comment only as `dr13check` if you must).

**The branch you check:** `feature/kindle-apnx`, tip **5a3301115**, by dr13, on main 7f0ad44e8. 20 files, +849 −77.
**Your branch:** `feature/kindle-apnx-check`, made at the tip: `git switch -c feature/kindle-apnx-check 5a3301115`.

## What dr13 says it did (claims to check)

Its whole report: `<main checkout>/build/orchestrator/dec11/dr13-report.md`; its brief: `Scripts/agents/briefs/2026-12-11/dr13.md`.
- **DR13:** `TextMouth/Parsers/KindlePageFile.swift` reads a Kindle book's .apnx page file (sources: the MobileRead wiki's "APNX" page and docs.fileformat.com; no GPL or LGPL code), checking every offset and count; a file whose type does not match the half of the book being read is ignored. Each page becomes an anchor Go to Page uses; with a page file, the book's own page-break elements no longer count as pages. The page file is chosen with its book (both apps; a new .apnx file type in both Info.plists) or found beside the book (the Mac), copied into the book's package only if it reads; on the iPhone the copier puts it in its book's scratch folder. A new `CompanionFiles` helper is shared with the transcript pairing.
- **R30:** `MOBIMarkup` and `KF8Book` stop making byte arrays at every tag; output should be byte-identical.
- **Tests:** `KindlePageFileTests` (new, both bundles: page-number styles, 16-bit entries, every cut-short copy, every changed byte, each broken rule, overflow; MOBI 6 and KF8 books; a real import), and a `PhoneImportCopyTests` case. It broke nothing on purpose to see a test fail.
- **Not run by any train:** its request rode train 1212-0241, which waited for GitHub from 02:41 and had given no result at 04:29 (if it gave up, its requests went back in the queue for the next train). The request named the Kindle classes, `DocumentGoldenTests` and `TextPipelineGoldenTests`; result in `<main checkout>/build/orchestrator/train/results/dr13.md`.
- **Uncertain:** no real .apnx was available; the KF8 case follows the wiki (positions count bytes of the assembled markup).

## Your task

1. **Review as a checker**, ranking each finding high, medium or low. Look hardest at:
   - **the parser:** bounds, integer overflow, a huge count in a small file, time and memory on a hostile file (no test may trap);
   - **the KF8 offsets:** confirm from the public sources what the positions count, and that the anchors land at the right words for a book with fragments;
   - **the file beside the book:** a Mac lookup must never make a test, or an import a person did not start, ask macOS for a protected folder; a page file chosen alone is refused, and a page file is never imported as a book;
   - **R30:** byte-identical output (the goldens), and no case-sensitivity change;
   - **lean code:** duplication with the transcript pairing, with its size in lines.
2. **Run the break-proofs** dr13 skipped, in a scratch copy, one at a time: no page anchors, page-break elements still counted beside a page file, the type check removed; confirm the named tests fail for that reason.
3. **Fix every high and medium finding** on your branch; fix a low one if it is small, or list it.
4. **Wait for dr13's train** with one background `python3 -I Scripts/agents/wait-for-result.py --agent dr13` (if the train gave up, its request rides the next one); a failure in its classes is yours to fix; one in another branch's class sharing the train is not: name it and go on.
5. **The docs** dr13 listed: `docs/user/reads-pages-and-limits.md` ("Pages in MOBI books"), `docs/architecture/state/imports-kindle.md`, `docs/user/adding-books.md`, `docs/developer/testing-formats.md`, `docs/architecture/shared-helpers-parsers.md` ("KF8Book and the guard"), `docs/architecture/parts-of-the-app.md` (`CompanionFiles`). Write them on your branch, each claim checked against the code, as `docs/agents/writing-docs.md` says; the iPhone's limit (a book chosen alone cannot reach its page file, because the picker grants only the file picked) is said where a person reads about it.

## Verification, if you change code

1. `make typecheck-tests REF=<tip>`, `make typecheck-ios-tests`, `make typecheck-ios`; `make lint-tests`, `make lint-docs`, the tools tests.
2. One train with dr13's classes and yours (`--areas readers,import,phone` or what `Scripts/agents/areas.conf` names for them).

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you; checking is work the user allows after 95% is used too; never read GPL or LGPL code); `issuelib show DR13 R30`.

## Report

At most 40 lines: the first line says whether you changed code, and which files; each finding with its rank, its place, and what you did; the break-proofs' results; each train's id and exact Executed lines (Mac and iPhone); what the iPhone got, or why not; what you left for the merge.
