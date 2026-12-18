# B26: a table's cells are read with ", " between them (GPT-6.3 Astra)

Slug: `astra-b26`. Issue: B26 (`issuelib show B26`, and DR35 beside it), assigned to you.
Branch: `fix/b26-table-cell-commas-astra`, made for you from local `main`.

A table's rows are read as paragraphs whose cells are joined by one space (`MarkdownParser.readTable`, `TextMouth/Parsers/MarkdownParser.swift:475`, and `HTMLReadingText`, which it matches). So "Alder Quay 4.2 0.6" can't be split into its cells by ear or on a braille display: a cell of two words sounds like two cells. The user decided on November 29 (question 12): read HTML and Word tables with ", " between cells, like the sheet readers already do.

## Items (one commit each, with its tests)

1. **First, settle what changes for a book already in the library, before any code.** Find whether a book's reading text is made once at import and stored in its package, or made again each time it opens. If it's made again, every saved place after a table (the reading position, bookmarks, page places, anything else stored as a place in the text) would point at different words after this change. Find how the project has handled such a text change before (search the docs with `doclib find "reading text"` and `doclib find "upgrade"`; look at the "pages upgrade" code and its tests). If existing books' places would move and there is no clear way to keep them, stop after this item and end your turn with your findings and a proposal; I'll answer.
2. **One cell separator, in one place** (no second copy): Markdown tables, HTML tables (EPUB, web pages, HTML files), and every Word or rich-text reader that builds table rows, joined by ", ". Find every table reader (`grep` for `readTable`, `<td`, `tableCell` and the like across `TextMouth/Parsers`); the sheet readers and `IWorkTableReader` already use ", ": share theirs if it fits. An empty cell must not leave ", , " or a trailing ", ". A cell that ends in its own punctuation keeps it.
3. **Tests,** each failing with its fix undone (say how you checked): a Markdown table, an HTML table, a Word table, an empty cell, a cell of two words, a one-cell row; and whatever item 1 found for books already in the library. Put them in the iPhone's unit bundle too if those readers' tests already are (`Scripts/agents/sync-ios-test-sources.py`, or however the project lists them).

## Neighbours

`astra-b73` works in the Kindle readers (`MOBIMarkup.swift`, `KF8*.swift`); stay out of those files. `b65check` is in the ZIP code. No one else is in the table readers tonight.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B26 DR35`; `doclib find "table"`; `MarkdownParser.swift`, `HTMLReadingText.swift`, the Word readers, `IWorkTableReader.swift`, and their tests.

## Builds tonight

The compile line on this Mac is long tonight. Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent astra-b26 --wait 40`, then the same with `--platform ios` (add `--tests` for a shared test file). If one gives up waiting for the lock, request the train anyway and say so.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas readers,import --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines, with the documentation wording (edit no Markdown), a changelog sentence, and what a book already in the library does.
