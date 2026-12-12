# fr78p5check (Opus): check and fix FR78 phase 5 before its merge

Slug: `fr78p5check`. Issue: FR78 (assigned to `fr78p5`; comment only as `fr78p5check` if you must).
**The branch you check:** `feature/formatted-text-p5`, tip **e9fb4f9d5**, built by fr78p5 (Fable), its train failures fixed and B58 merged in by fr78p5int (Opus).
**Your branch:** `git switch -c feature/formatted-text-p5-check e9fb4f9d5`.

Phase 5 is FR78's last planned phase: Formatted Text shows an EPUB's, an HTML book's, a DAISY 2.02 book's or a web archive's own document, with its pictures, tables, MathML, footnote links and style, on both apps.
It is about 1,840 lines in the app (the plan estimated 700), 1,220 in tests and 689 in the catalog, so review it as the largest branch of the week.

## Claims to check

Reports: `<main checkout>/build/orchestrator/dec11/fr78p5-report.md` (the build, its decisions and its three questions) and `fr78p5int-report.md` (four train fixes, one app fix, the B58 line).
Briefs: `Scripts/agents/briefs/2026-12-11/fr78-p5.md` and `fr78-p5-int.md`.
- **The book's own document** shows only when at least 85% of the chapter's words are found in it (and 0.5 of the span); otherwise TextMouth's own page shows and `FORMATTED_ALIGNMENT` logs the counts. A document over 2 MB and a web archive over 32 MB are not shown (both estimates).
- **Nothing outside the book loads:** the scheme handler serves only paths inside the book, under `ArchiveEntryLimits.standard`, and the content rules block every other URL (`FormattedTextOwnMarkupTests.testABooksOwnDocumentLoadsNothingButTheBooksOwnFiles`). Web archives show their saved pictures and style sheets, never scripts.
- **The chapter-to-document map** is cached in the Caches folder ("Formatted Documents"); its key reads the file's size and date fresh each time (fr78p5int's 8e172dafe). A file read in progress keeps its stopped request alive (609894fd7).
- **VoiceOver:** a picture is named by its description, or "Picture" when it has none (unless the book marks it as decoration); a footnote link says where it goes; links within the book move the view and VoiceOver, never speech; Go Back returns to the link; TextMouth's style sheet, last, shows any element with aligned text that the book's style hides.
- **The reading text and speech are unchanged:** phases 0 to 4's classes pass.
- **Use the book's style** (Settings, Reading; portable, on) turns the book's style sheets off, on both apps, with its four lines in all 24 languages.
- **The B58 line** in `FormattedTextScript.swift`: `const next = mark && (sentenceRange || (aligned && s1 > s0)) ? blockAt(s0) : -1;` keeps both behaviours.
- Train 1212-0543 passed with phase 5 at 31387de2: Mac "Executed 10569 tests, with 49 tests skipped and 0 failures", iPhone "Executed 4077 tests, with 9 tests skipped and 0 failures". fr78p5int's train at e9fb4f9d5 (after the B58 merge) is queued; its result will be in `build/orchestrator/train/results/fr78p5int.md` of the main checkout, and fr78p5int fixes what it finds on the same branch: merge its later commits into yours.

## Your task

1. **Review as a checker**, ranking findings high, medium or low. First, everything a book's own file can reach:
   - the path rule against `..`, percent-encoded and doubly encoded dots and slashes, absolute paths, backslashes, a ZIP entry name with `../`, and a link inside a folder book;
   - the content rules against every way a page asks for something: `<img srcset>`, CSS `url()` and `@import`, `<link rel=preload>`, `<meta http-equiv=refresh>`, `<iframe>`, `<object>`, `<embed>`, SVG `<image href>` and `<use href>`, `data:`, `blob:`, `file:` and `javascript:` URLs, and a form's submission;
   - whether a book's own `<script>` can run in an EPUB or HTML book, not only in a web archive.
   Then the alignment (each floor, a chapter shared by several documents, the DAISY 2.02 pairing rule), the map's cache, the time of a book's first look (it parses the whole EPUB), and lean code with sizes in lines (the build came to 2.6 times the plan's estimate: name what repeats).
2. **Break-proofs** the builder did not run, in a scratch copy, never on a branch: remove the inside-the-book check, the content rule, each alignment floor, and the cache key's fresh read; say which tests fail and why. Proofs that need the hosted web view run on GitHub, in at most one hand-sent run, and only while no train holds the test branch (TL63).
3. **Fix every high and medium finding** on your branch; fix a small low one or list it.
4. **The iPhone:** the code is shared, and the web view tests are Mac only, as phases 0 to 4's are. Say what the iPhone has, what tests it, and any risk only the iPhone's web view carries. The changelog line for phase 5 must say what the iPhone has, or why not (the user's rule of December 11).
5. **The docs** the builder listed: `docs/architecture/formatted-text.md` (the book's own document: source, map and cache key, alignment and scores, the hidden-word rule, shared documents, the second lockdown policy and the `/own/` addresses, the script's new functions and its `link` message), `formatted-text-links.md` (links within the book, Go Back), `state/logs.md` (`FORMATTED_ALIGNMENT`), `docs/developer/testing-formatted-text.md` (the three new classes), `docs/user/reader-windows.md` and `reader-on-iphone.md` (what shows, links, Go Back), `settings.md` and `config-json.md` (`usesBookStyle`), and the Caches page ("Formatted Documents").

The user's questions 8, 9, 10 and 16 in `humanQuestions/2026-12-11.md` cover the "Picture" name, links and speech, Dark Mode with the book's style, and a wordless chapter such as a cover. Keep what was built for them; add a question only for a new choice.

## Verification, if you change code

`make typecheck-tests REF=<tip>`, `make typecheck-ios`, `make typecheck-ios-tests`; `make lint-tests`, `make lint-l10n`, `make lint-layers`, `make lint-docs`, the tools tests; one train with phase 5's classes and yours: `--areas formatted,import,places,settings,phone --mac-size --ios-size`.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph is last night's: the weekly window reset at 07:00 on December 12; work this task to its end at a normal pace); `issuelib show FR78`; `research/RENDERED-VIEW-BUILD-2026-12-07.md`, "Phase 5" and "Decisions: links, style, and later work".

## Report

At most 50 lines: first line, whether you changed code and which files; each finding with its rank, its place, and what you did; the break-proofs; each train's id and exact Executed lines (Mac and iPhone) and both app sizes; the iPhone's half; what you left for the merge.
