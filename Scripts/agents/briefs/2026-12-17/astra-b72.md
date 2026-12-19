# B72: Cancel during a comic archive's or a Word document's import ends it quietly (GPT-6.3 Astra)

Slug: `astra-b72`. Issue: B72 (`issuelib show B72`), assigned to you.
Branch: `fix/b72-cancel-comics-word-astra`, made for you from local `main`.

Cancel during a comic book archive's or a Word document's import is lost or misreported in the places the issue lists. A Cancel is shown as "could not be read as a comic book archive" (`PageImageArchive.swift:82` turns every error but `OwnArchiveError` into `notAnArchive`). A RAR, 7z or tar comic's stand-in is written with `isCancelled: { false }` (`ArchiveStandIn.swift`). The metadata listing turns Cancel into no metadata, and the import then copies the whole comic (`PageImageArchive.swift:200`, `FileImportService.swift:397`). The ComicInfo parse's `try?` swallows it (`PageImageArchive.swift:274`). `refuseIfLocked`'s scan of a central directory of up to 64 MB never checks it (`ZipCentralDirectory.swift:126`). The Word reader's part parsers (styles, numbering, relationships, metadata) don't hear it in the middle of a part.

## Items (one commit each, with its tests)

1. **Each place hears Cancel and rethrows `ImportCancelled`.** The comic error mapping keeps `ImportCancelled`, and any cancellation a decoder throws, apart from `notAnArchive`.
2. **One Cancel helper on `PackageSAXParser`,** taking the interval, in place of `DOCXSAXParser.stopIfCancelled` (`DOCXParser+SAXParser.swift:28-57`) and `DTBookToMarkdownConverter`'s two copies (`DAISYParser+TextExtraction.swift:85-93`, `:455-462`), and used by the ComicInfo parse too: about 10 lines fewer.
3. **Tests,** each failing with its fix undone (say how you checked): for each place, a cancelled import ends quietly, with no alert and nothing copied into the library. Put them in the iPhone's unit bundle too where the neighbouring tests are.

## Neighbours

gemini-b71 works on the DAISY reader's file reads (`DAISYParser.swift`, about lines 931 and 1148, and `MarkdownCacheService.swift`). Your item 2 touches `DAISYParser+TextExtraction.swift`'s Cancel checks only: say on the board when you do.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B72 FU48`; `doclib find "Cancel"`; `TextMouth/Parsers/PageImageArchive.swift`, `ArchiveStandIn.swift`, `ZipCentralDirectory.swift`, `DOCXParser+SAXParser.swift`, `PackageSAXParser`, `FileImportService.swift`, and their tests (the import Cancel tests show how a quiet Cancel is checked).

## Builds tonight

The compile line on this Mac is long tonight (two hours at its worst). Run each type-check directly with a 40-minute cap instead of through make: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent astra-b72 --wait 40`, then the same with `--platform ios` (add `--tests` for a shared test file). If one gives up waiting for the lock, request the train anyway and say so.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas import,readers --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 40 lines, with the documentation wording (edit no Markdown) and a changelog sentence for both apps.
