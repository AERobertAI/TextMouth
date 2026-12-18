# B43 and B45: Add from URL's archive skips After Importing a Book, and two refusals read right (Gemini 4 Neon)

Slug: `gemini-b43`. Issues: B43 and B45 (`issuelib show B43 B45`), assigned to you.
Branch: `fix/b43-b45-add-from-url-gemini`, made for you from local `main`.

**B43.** An archive that Add from URL downloaded is imported through `importFiles` (`LibraryViewModel+Import.swift:754`, in `importWebDownload`), which applies the "After Importing a Book" setting to TextMouth's own working copy of the download. With "Ask", the listener is asked about a file they never chose; with "Delete", TextMouth deletes its own temporary copy (harmless). The default, "Keep", is unaffected.

**B45.** Two of Add from URL's refusals read wrongly in edge cases: "The page at … is larger than TextMouth reads." (`FeedNetwork.swift:274`, `feedFetchError.downloadMessage.tooLarge`) is also said for a file that isn't a web page; and a refusal for lack of room says "(Zero KB)" when the disk is already inside its reserve and the download's size is unknown.

## Items (one commit each, with its tests)

1. **B43:** a flag on `importFiles` (as the issue names it) so a copy TextMouth made itself never goes through "After Importing a Book": not asked about, never deleted by that setting, and removed by Add from URL's own cleanup as today. Every other caller keeps today's behavior. On both apps (the iPhone's import shares this code; check `PhoneImportCopier.swift:291`).
2. **B45, the size refusal:** a file that isn't a web page is named as a file, not a page, in a short sentence.
3. **B45, the room refusal:** when the size is unknown and the disk is inside its reserve, the sentence says there is no room without a "(Zero KB)".
4. **Translations:** every new or changed line in all 24 languages through `Scripts/l10n/l10n.py`, as `docs/developer/translation.md` says, in the same commit as its English.
5. **Tests,** each failing with its fix undone (say how you checked): with "Ask" and with "Delete", an archive from Add from URL imports with no question and no deletion by the setting, and a chosen file still gets both; each refusal's words in its two cases.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B43 B45 FR67`; `doclib find "Add from URL"`; `TextMouth/ViewModels/LibraryViewModel+Import.swift` (`importFiles`, `importWebDownload`), `LibraryViewModel+Duplicates.swift` (the setting's question), `TextMouth/Feeds/FeedNetwork.swift`, the web download code, and their tests.

## Builds tonight

Run each type-check directly with a 40-minute cap: `python3 -I Scripts/ios/typecheck.py --platform macos --tests --ref <tip> --agent gemini-b43 --wait 40`, then `--platform ios --tests`. If one gives up waiting for the lock, request the train anyway and say so. The next train is a merge gate that carries only the orchestrator's merge requests: your request is held and put back in order for the train after, so don't re-request.

## Stop

Merge main with `--no-ff`; `make lint-tests`; `make lint-l10n`; the type-checks above; one train with `--areas import,web,library --classes <your classes>`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, at most 30 lines, with the documentation wording (edit no Markdown) and a changelog sentence for both apps.
