# B64: the iPhone's refusal of an old Word file names what it refuses (Gemini 4 Neon)

Slug: `gemini-b64`. Issue: B64 (`issuelib show B64`), assigned to you.
Branch: `fix/b64-old-word-refusal-gemini`, made for you from local `main`.

`PhoneImportWording.wordSixOrNinetyFiveRefusal` calls the refused file "a Word 6 or Word 95 document", but both apps read Word 6 and Word 95, so only a file older than Word 6 reaches that sentence. The words should name what is refused.

## Items (one commit each, with its tests)

1. **Find exactly what reaches the refusal,** by reading the Word readers (the own Word 97-2003 reader and its Word 6/95 path) and the iPhone's import: which files, by version or by what their header says. Give the answer, with file:line, in your report; also say what the Mac does with the same file.
2. **The sentence names what is refused,** short, in the iPhone's import wording, and its symbol's name follows (rename `wordSixOrNinetyFiveRefusal` to match, updating every caller).
3. **Translations:** the changed line in all 24 languages through `Scripts/l10n/l10n.py`, as `docs/developer/translation.md` says, in the same commit as its English.
4. **Tests,** failing with the fix undone (say how you checked): a file of the refused kind gets the new sentence; a Word 6 or Word 95 file imports.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B64`; `TextMouth/Phone/PhoneImportWording.swift`, `TextMouth/Phone/Parsers/PhoneImportRefusal.swift`, the Word readers under `TextMouth/Parsers/`, and their tests.

## Builds tonight

Run each type-check directly with a 40-minute cap: `python3 -I Scripts/ios/typecheck.py --platform ios --tests --ref <tip> --agent gemini-b64 --wait 40`, and `--platform macos --tests` if you touch shared code. If one gives up waiting for the lock, request the train anyway and say so. The next train is a merge gate that carries only the orchestrator's merge requests: your request is held and put back in order for the train after, so don't re-request.

## Stop

Merge main with `--no-ff`; `make lint-tests`; `make lint-l10n`; the type-checks above; one train with `--areas import,phone,readers --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown) and a changelog sentence (the iPhone's, and why the Mac needs none if it doesn't).
