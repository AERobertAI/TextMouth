# B73: Kindle page places never change the spoken text (GPT-6.3 Astra)

Slug: `astra-b73`. Issue: B73 (`issuelib show B73`, and DR13, the page-files work it reviews), assigned to you.
Branch: `fix/b73-kindle-page-anchors-astra`, made for you from local `main`.

A Kindle book's page places come as byte offsets. TextMouth writes a page anchor at that byte, and three things go wrong, each of which changes what is spoken: an anchor inside a UTF-8 character or a character reference splits it; a KF8 page before a document's body is lost, or at byte 0 lands before `<?xml` and changes how the file is parsed; and an anchor inside a contents link stops the generated contents from being recognised, so it is read aloud. The issue names the lines.

## Items (one commit each, with its tests)

1. **One safe place for an anchor**, one helper that the MOBI 6 path and the KF8 path both call before writing an anchor (no second copy): never inside a tag (today's rule), never between a UTF-8 lead byte and its continuation bytes, never inside `&…;`, and ideally at the start of the word, so a page never splits a word in speech.
2. **KF8 places before the body** move to the body's start, after any XML declaration, as MOBI 6 places already do (`MOBIBook.swift:321`).
3. **The generated contents** is recognised on its markup without page anchors.
4. **Tests,** each failing with its fix undone (say how you checked): a page at every byte of a paragraph with multibyte characters and an entity, the text equal to the book read without page places; a page at byte 0 of an XML skeleton; a page inside a contents link. Put them in the iPhone's unit bundle too if the Kindle tests already are (`Scripts/agents/sync-ios-test-sources.py` or how the project lists them).

## Neighbours

No other agent works in the Kindle readers tonight.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B73 DR13`; `doclib find "KF8"` and `doclib find "page files"`; `TextMouth/Parsers/MOBIMarkup.swift`, `KF8Layout.swift`, `KF8Book.swift`, `MOBIBook.swift`, `MOBIText.swift`, and their tests.

## Builds tonight

The compile line on this Mac is long tonight (two hours at its worst). Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent astra-b73 --wait 40`, then the same with `--platform ios` (add `--tests` for a shared test file). If one gives up waiting for the lock, request the train anyway and say so.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas readers --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines, with the documentation wording (edit no Markdown) and a changelog sentence.
