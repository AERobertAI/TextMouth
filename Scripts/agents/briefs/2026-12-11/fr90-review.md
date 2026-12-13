# fr90rev (Fable): review the EPUB package editor and the iPhone's "Also write to the library's copy of the EPUB file", fix what you find, and hand off

Slug: `fr90rev`. Issue: FR90 (iPhone), held by fr90's branch: comment through the board only.
**Your branch:** `git switch -c feature/fr90-iphone-epub-details-check 7fb1ad6b2` (fr90's tip), then `git merge --no-ff feature/fr33-fr89-iphone-reread-check` (its tip, d91e28f22 or later).
- **Why on FR33/FR89's branch** (the orchestrator's decision, not the user's): the two conflict in `PhoneBookInfoSheet.swift` (keep both `reread:` and `isCloudOnly:`) and `docs/user/book-information.md`. FR33/FR89 is further along and merges first. FR84 sits on DR27's branch the same way.
- Merge fr33fr89train's later commits before each train (it posts them on the board). After FR33/FR89 is in main, merge main with `--no-ff`.

## Why

fr90, a Fable builder, gave the iPhone Book Information's "Also write to the library's copy of the EPUB file":
- `EPUBPackageEditor` (`TextMouth/Parsers/EPUBPackageEditor.swift`, shared) changes only the values typed, in the package document's own bytes;
- the iPhone's Save writes through it; the Mac stays on `XMLDocument`.
Its report is `build/orchestrator/dec11/fr90-report.md` in the main checkout: read it first, including its handoff note.
- **The three type-checks were clean.** Its train is requested (`fr90`, at 7fb1ad6b); the result goes to `build/orchestrator/train/results/fr90.md`. Read it if it has come by the time you finish, but never wait for it.
- **The user's rule this week** (November 28): Fable builds and does the reviewing. It stops at its train request with a handoff note, and another agent waits on GitHub.

## Your task, in this order

1. **Review as a checker**, and fix what you find, each fix with a test that fails without it:
   - **The same choices as the Mac.** `EPUBParser.writeMetadata` sets the first `title`, the `creator` with the author role or else the first, and the first `publisher` and `date`. Prove the editor picks the same elements on every package shape, including:
     - EPUB 2's `opf:role` and EPUB 3's `refines` role;
     - several creators, and an author changed where `file-as` is present;
     - elements added when missing.
     Say where the two apps' results differ in anything but bytes.
   - **Every other byte kept.** Default and prefixed namespaces, comments, entities, CDATA, a byte order mark, a package that isn't UTF-8, and a title or author holding `&`, `<`, quotes, or characters outside the Basic Multilingual Plane.
     The byte comparison ran only in a stand-alone harness: make sure the real tests in both bundles prove it.
   - **The Mac's change.** On both apps, the rewritten package entry is now deflated when the old one was; it was always stored before.
     Check `mimetype` stays first and stored, and every other entry's bytes are unchanged. Check a book written this way opens in TextMouth and passes the EPUB check TextMouth's export uses, if one exists.
     Name this Mac change for the changelog.
   - **The 2^63 guard** (`5205a4d61`, after B65): it refuses before copying. Check it against B65's own cases.
   - **A failure part-way** leaves the file as it was, on the iPhone and the Mac.
   - **The main thread.** The write runs on it, as on the Mac. Measure the save of a large EPUB (tens of MB, made in a test, never the user's library), and say whether iOS's watchdog could end the app. Move it off the main thread only if both apps can share the move.
   - **VoiceOver.** The switch is one element with the Mac's label and hint. A refusal is announced once, in the Mac's words, and is shown under the switch. Focus stays on Save.
   - **Sync.** The changed EPUB uploads when its size or modification time changes. Check what happens when two devices write the same book's details.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **The docs:** run `doclib affected`; `book-information.md` and the sync page.
3. **Your train:** `python3 -I Scripts/agents/build-train.py request --agent fr90rev --branch feature/fr90-iphone-epub-details-check --areas import,library,sheets,phone --classes <fr90's classes, FR33/FR89's Book Info classes, and yours> --ios-size --note "FR90 review, on FR33/FR89"`.
   Before it, check with `git merge-tree` that your tip merges with the branches in `build/orchestrator/train/queue/` except in `project.pbxproj`.
4. **Hand off and stop.** Write the handoff note in your report, and stop without waiting for the train. Stop your own background waits before reporting. Another agent then waits for the train and fixes.
   The note gives your branch and tip, which FR33/FR89 commit you are on, the train request, what to watch in its result (fr90's own result too, if it came), and the known risks.
5. **fr90's question for the user** stays a question (should the Mac also write the iPhone's way?), but give its facts: what the Mac's pretty printer changes in a real package today, shown on a sample.

## Rules for this branch

- **Tonight** `make check` runs on this Mac for the release (from 02:00 at the latest), and your type-checks wait for the heavy lock meanwhile: keep reading and writing. When it starts, the shared type-check folders are cleared, so your next type-check builds from the start. If one waits more than 15 minutes with no compiler running, tell the orchestrator on the board. Delete nothing that isn't yours.
- **Nearby branches.** fr33fr89train owns FR33/FR89's branch; dr32, fr88 and fr84 change nearby files (`ScreenOrderUITests.swift`, `project.yml`, the String Catalog). Keep your changes apart from theirs.
- **No test** reads the user's library, reaches the network, plays sound, or traps.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on. Every `rm` takes a literal or relative path.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests`, `make lint-a11y` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/fr90.md`, fr90's own brief, and `fr33fr89-train.md`.
- `Issues/FR90.md` and `Issues/B65.md`.

## Report

At most 30 lines:
- the commits;
- each finding, with its severity, its fix commit, and the test that proves it;
- the checks' results;
- the train request;
- the handoff note;
- what the changelog should say for both apps, the Mac's deflate change included;
- anything left, with any decision of yours marked as yours.
