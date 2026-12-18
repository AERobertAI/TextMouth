# B71: a DAISY 2.02 book whose text or SMIL file is damaged is refused, not imported as headings (Gemini 4 Neon)

Slug: `gemini-b71`. Issue: B71 (`issuelib show B71`), assigned to you.
Branch: `fix/b71-daisy-damaged-file-gemini`, made for you from local `main`.

A DAISY 2.02 book's text file or SMIL file that the file provider refuses as damaged (past its size limit, declaring 2^63 bytes, or one that won't inflate) is treated as a missing file today: `DAISYParser.swift` reads both with `try?` (about lines 931 and 1148). So the book imports with only its NCC headings, and nothing tells the listener. A missing file stays a fallback, as today; a damaged one refuses the book with the import's damaged-book sentence. The issue names the lines, and a third place in `MarkdownCacheService.swift`.

## Items (one commit each, with its tests)

1. **One helper** that returns nil only for a missing file and rethrows every other error, called by every place the issue names (no second copy). Read how the provider says "missing" before you choose what counts as missing.
2. **Tests,** each failing with its fix undone (say how you checked), with `DAISYMalformedXMLTests`' 2.02 package: a text file that won't inflate, and a SMIL file that won't inflate, each refused with the damaged-book sentence and never imported as headings; a text file that is simply missing still imports as it does today. A file declaring 2^63 bytes can trap: its test runs only on GitHub (find how the archive tests mark such a test), never on this Mac.
3. Put the tests in the iPhone's unit bundle too if the DAISY tests already are there.

## Neighbours

No other agent works in the DAISY reader's file reads tonight. astra-b72 works on Cancel in the comic archives and the Word parts, and may move `DAISYParser+TextExtraction.swift`'s Cancel check into one shared helper: leave that file's Cancel checks alone, and say on the board before you touch that file at all.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B71`; `doclib find "DAISY 2.02"`; `TextMouth/Parsers/DAISYParser.swift` and its extensions; `MarkdownCacheService.swift`; `DAISYMalformedXMLTests` and the DAISY import tests.

## Builds tonight

The compile line on this Mac is long tonight (two hours at its worst). Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent gemini-b71 --wait 40`, then the same with `--platform ios` (add `--tests` for a shared test file). If one gives up waiting for the lock, request the train anyway and say so.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas import,readers --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines, with the documentation wording (edit no Markdown) and a changelog sentence for both apps.
