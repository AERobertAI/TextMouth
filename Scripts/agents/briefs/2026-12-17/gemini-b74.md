# B74: a Kindle book imported with its page file can be taken back after Remove from Library Only (Gemini 4 Neon)

Slug: `gemini-b74`. Issue: B74 (`issuelib show B74`), assigned to you.
Branch: `fix/b74-page-file-not-content-gemini`, made for you from local `main`.

**The problem.** A Kindle book imported with its `.apnx` page file keeps that file in its package, beside the book, so that Redo Text Extraction finds it (`KindlePageFile.beside(_:)`). But `PackageFileNames.isPackageContentName` (`TextMouth/Parsers/PackageFileNames.swift`, about line 126) counts the `.apnx` as a file that could be the book. So after Remove from Library Only, taking the package back fails with "the package holds more than one file that could be the book". Three reviewers of three makers found this independently on December 17, and two blind referees confirmed it on main.

## Items (one commit each, with its tests)

1. **The rule.** A top-level page file in a package, in any capitals (`.apnx`, `.APNX`), isn't the book's content, as `transcript.json` and `podcastChapters.json` aren't. Use `KindlePageFile.fileExtension`, not a second spelling of "apnx".
   - Find every place that relies on `isPackageContentName`.
   - Make sure the page file still travels wherever the book does: sync, backup, a package moved or exported whole, and Redo Text Extraction (which must still find it beside the book). Say in your report how you checked each.
2. **Tests,** each failing with its fix undone (say how you checked):
   - Import a Kindle book with its page file, remove it from the library only, then take the package back: the book comes back with its pages.
   - A package holding the book and `HARBOUR.APNX` is read the same way.
   - A package holding only a page file is still refused, as a package with no book is today.
   - Use the repository's Kindle fixtures. Find how `KindlePageFileTests` and the package tests build theirs.
3. **The iPhone.** Put the tests in the iPhone's unit bundle too if the package tests already are there, and say what the iPhone does: it imports a book and its page file chosen together in Files.

## Neighbours

The orchestrator is merging a gate of nine branches into main over the next hours, among them B73 (Kindle page places), B44 (package names) and B72 (Cancel in archives).
- **Merge main before your train** (`git merge --no-ff main`), and again before your report if main moved.
- No other agent works on `PackageFileNames.swift` tonight. Say on the board before you touch `FileImportService.swift` or `LibraryViewModel+Import.swift`: other branches change them.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B74`; `doclib find "page file"`; `TextMouth/Parsers/PackageFileNames.swift`; `TextMouth/Parsers/KindlePageFile.swift`; how Remove from Library Only and taking a package back work (`doclib find "Remove from Library Only"`).

## Builds tonight

Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent gemini-b74 --wait 40`, then the same with `--platform ios --tests`. If one gives up waiting for the lock, request the train anyway and say so.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas import,library --classes <your classes>`; then end your turn as `outside.md` says.

Report as `common.md` and `outside.md` say, in at most 40 lines. Include the documentation wording (edit no Markdown) and a changelog sentence for both apps.
