# B46: a RAR import's leftover stand-in is cleared at the next launch (GPT-6.3 Astra)

Slug: `astra-b46`. Issue: B46 (`issuelib show B46`), assigned to you.
Branch: `fix/b46-rar-standin-leftovers-astra`, made for you from local `main`.

A RAR import writes a stand-in, `rar-<UUID>.zip` of up to 4 GB, in the temporary folder (`ArchiveStandIn.swift:194`). If TextMouth quits within that minute, the stand-in stays, and nothing removes it at the next launch. The user was asked (their question 62 of November 30, not yet answered) whether to clear such leftovers at launch as other leftovers are; the recommended answer is yes, and you build that.

## Items (one commit each, with its tests)

1. **Clear TextMouth's own leftover stand-ins at launch,** beside `ArchiveExtractionDirectory.removeLeftovers()` (called from `LibraryViewModel+Import.swift:528`), on both apps. Only files TextMouth itself names (`rar-` + a UUID + `.zip`) in TextMouth's own temporary folder, never anything else there, and never one an import still running in this launch is using.
2. **If other stand-ins** (7z, tar, or any `ArchiveStandIn` kind) are written the same way, clear those by the same rule, and say which you found.
3. **Tests,** each failing with its fix undone (say how you checked): a leftover stand-in is removed at launch; a file of another name beside it is kept; one in use by an import is kept.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B46`; `TextMouth/Archives/ArchiveStandIn.swift`, `ArchiveExtractionDirectory` and its leftover removal, `LibraryViewModel+Import.swift` around line 520, and their tests.

## Builds tonight

Run each type-check directly with a 40-minute cap: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent astra-b46 --wait 40`, then `--platform ios --tests`. If one gives up waiting for the lock, request the train anyway and say so. The next train is a merge gate that carries only the orchestrator's merge requests: your request is held and put back in order for the train after, so don't re-request.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-checks above; one train with `--areas import,rar,storage --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown) and a changelog sentence for both apps.
