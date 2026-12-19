# Wave 6: the night of December 18-19, after merge gate BC

Read `common.md` first, `outside.md` too if you are not Claude, then "For everyone" here and your own section.

## For everyone

- **Base:** local main at 9d648f1fe or later. All 24 branches of gate BC are in it, so `common.md`'s "Local main is" line is out of date.
- **Where your work goes:** the gate after 0.6.9. Nothing of this wave merges before 0.6.9's candidate is cut.
- **The release's `make check`** starts some time after 01:00 and holds the heavy-work lock for about 50 minutes. Your type-checks wait for it by themselves. Don't run the tools tests while `pgrep -f "run_locked.py make-check-expwt"` finds a process: they load the processor, and some of its tests measure time.
- **The tools tests are for every branch,** also one that changes nothing in `Scripts/`. They hold rules on the Swift tests. Tonight B23 and B24's merge stopped on one of them: a file that is also in the iPhone's unit tests named `SpeechService`, and the branch's check had skipped the tools tests.
- **Train requests:** `--classes` takes test class names and `--areas` takes area names. A class name given to `--areas` runs nothing.
- **Refusing too much is a bug too.** Four of B28's findings were valid books that a new check refused. Beside each test of a refusal, put a test of the nearest valid file that must still work.
- **The week's Claude allowance ends at 07:00 Eastern.** Commit after each step that compiles.

## w6imports (Opus): B76 and B78

Branch `fix/b76-b78-import-listing-cancel`.

**Goal.** A damaged ZIP is refused in words the listener hears, never imported with files missing. Cancel during an import always ends it quietly.

1. **B76.** Hold each import's listing to the archive's end record with `ArchiveListing.refuseShortListing` (`ArchiveEntryReader.swift`), in `ArchiveExtractor.extract` and every other reader of a listing that the issue names. Find the rest yourself.
   - Valid archives whose count can differ from the listing must still import. Check at least these: more than 65,535 entries with no ZIP64 record (some writers store the count modulo 65,536), data before the first entry, an archive comment, and an empty archive.
   - Keep the cost linear: no second walk of a large archive where the first already counted.
2. **B78.** Its five places, each with a test in `PackageImportCancellationTests` that fails first.

## w6words (Opus): B81

Branch `fix/b81-word-starts`.

**Goal.** In Chinese, Japanese and Thai, a place goes to the word it names, not back to its paragraph's start.

- Make one shared rule for where a word starts, and use it in B73's Kindle page reader (`MOBIMarkup.swift`, `wordStart` and `beginsWord`) and in each place the issue lists.
- Text with spaces between words must give the same places as today, in every format. Show it with the existing tests and a comparison of the old and new rule over the repository's own text fixtures.
- A saved place still opens at the same character.
- Speech resumes at the start of a word: no character dropped, none said twice that wasn't before.
- The rule looks only at a short stretch around the place, never a whole chapter. Say what one call costs on a paragraph of 100,000 characters with no spaces.
- Test each listed place in all three languages.

## w6rereads (Opus): B79 and B80

Branch `fix/b79-b80-rereads`.

**Goal.** A book that can't be read again is tried once for each reader version, not at every launch. Redo Text Extraction says which books it couldn't read.

1. **B79.** Stamp a book whose re-read was refused, with one line in the debug log.
   - A passing failure must not be stamped: a cloud file that isn't downloaded, a volume that isn't there, a full disk, a Cancel. List every error a re-read can throw, and which side you put it on.
   - The next rise of the reader's version tries every book again.
2. **B80.** The finishing sentence says how many books couldn't be read, and names them. Keep it listenable when there are many: your choice, with the reason. Each failure writes one debug-log line, the cache writer's too.

The iPhone has no Redo Text Extraction yet (FR91), so B80's sentence is the Mac's only; B79 is for both.

## w6silence (Opus): B85

Branch `fix/b85-silent-imports`.

**Goal.** Every import ends in words that a VoiceOver user hears.

- The issue's three places. For each, test what is said, in what order, and at what priority.
- In the first, remove only a copy that this import made itself. Never remove a package the user kept: prove that with a test.
- Then list every other way an import can end, on the Mac and on the iPhone, with the sentence each one says. Fix any that says nothing, if the fix is small; otherwise report it.

## astra-fr87 (Astra): Folder Settings on the iPhone

Branch `feature/fr87-iphone-folder-settings-astra`. This is one part of FR87; its other parts stay open.

**Goal.** An iPhone listener opens a folder's settings and gets what the Mac's Folder Settings sheet gives.

- The Mac's sheet is `Views/Library/FolderSettingsSheet.swift`, with `FolderSettingsModel` in the same file, `Models/FolderSettingsWording.swift` and `LibraryFolderSettingsTarget.swift`. Share the model and the words; write no second copy. Move the model to a shared file if the iPhone's target can't reach it there.
- Offer it wherever the iPhone offers a folder's other actions: the folder row's actions, and the folder's own screen if it has a menu. Use the Mac's name, "Folder Settings".
- Show the folder's name as a heading, its facts (each one element to VoiceOver, its label then its value), what happens when a book ends, and skipping finished books.
- Leave out "Open the next book in": the iPhone has no windows. A value the Mac saved there must survive a change made on the iPhone.
- **A choice must act.** Show first, in code and with a test, that the iPhone follows the folder's choices when a book ends. If it doesn't, make it follow them through the policy the Mac uses. A control that does nothing is worse than none.
- A feed's folder keeps its Feed Settings.
- The sheet works with VoiceOver's escape gesture and at the largest text sizes. Where focus goes when it closes is part of the design.

## astra-fr91 (Astra): Compare Libraries on the iPhone

Branch `feature/fr91-iphone-compare-libraries-astra`. This is one part of FR91; its other parts stay open.

**Goal.** An iPhone listener compares the library on the iPhone with another copy of it, and reads the differences one sentence at a time, as on the Mac.

- The Mac's sheet is `Views/Settings/CompareLibrariesSheet.swift`; the work is in `LibraryComparisonModel.swift`, `LibraryComparison.swift` and `LibraryComparisonWording.swift`. Share them; write no second copy.
- Put it in the iPhone's Settings with its other storage items. Choose the other copy with the system's folder picker. Say in plain words, before the picker opens, what to choose.
- Hold the picked folder's security-scoped access until the reading ends, however it ends: finished, stopped, failed, or the sheet closed.
- It reads both copies and changes neither. A file that is only in iCloud is listed among the files not read; never start a download.
- Say the count of differences first, then one row for each difference and a separate list for the files not read. Then Copy Results, Stop while it works, and Done.
- It must not stall or run out of memory on a large library: say what it holds in memory at its highest.
- Leaving the app while it works must not leave it half done without a word.
- The sheet works with VoiceOver's escape gesture and at the largest text sizes.
