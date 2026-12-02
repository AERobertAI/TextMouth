# Everything that belongs to a book travels with it: inventory and design

Research and design, November 30, 2026, for FU25, FU26, FU27 and FU29, by syncall.
No code is written yet; where this design and the code differ later, the code wins.
It was read from main at 282b9efa6 (0.6.3), and from `feature/add-from-url-2-check` at 99fc59dcd for the web record.
The user's words: "Yes, all book data should sync pretty much", and "Make sure everything is generalized to travel with its book".

## The inventory

Each row is one piece of per-book data.
"Register" is a key of `SyncBookField`; "files" is B37's changed-content path (`StoreBackup.travels`); "content" is the `SyncContent` value a book's first row is made from.

| Data | Where it is stored | Travels today | Should it |
|---|---|---|---|
| Title, author, publisher, publication date, album, genre, year, and which were edited by hand | row, record | register each, `byHand` | yes, as now |
| Folder | row (`folderPath`) | register `folder` | yes, as now |
| Voice, speed, pitch, skip units, end-of-book rule | row, record | registers | yes, as now |
| Place, skipped and waiting headings, last opened | row, record | registers | yes, as now |
| Bookmarks | row, record | one key each | yes, as now |
| Reading list place, Keep on All Devices | library, registers | registers | yes, as now |
| Format, checksum, date added, word count, duration | row, record | content | yes, as now |
| The book's own files | package | files | yes, as now |
| Picture descriptions, and the copy before describing again | package | files | yes, as now |
| Transcript, and the copy before cleanup | package | files | yes, as now |
| An audiobook's edited text (it is written into the transcript) | `transcript.json` | files | yes, as now |
| Podcast chapters, and the set-aside copy | package | files | yes, as now |
| A recording's origin and original take | `origin.json`, `original-take.caf` | files | yes, as now |
| Audio edits, their takes and originals | `audioEdits/` | files | yes, as now |
| A book's own originals choice (`policyOverride`) | `edits.json`, `origin.json` | files | yes, as now |
| Text encoding and who chose it (FU25) | row, record | no | yes: shared value `textEncoding` |
| Braille table, its version and origin (FU25) | row, record | no | yes: shared value `brailleTable` |
| Braille file characters (FU25) | row, record | no | yes: shared value `brailleFileCode` |
| ISBN, language, EPUB identifier and version | row, record | no | no: each device reads them from the file, and no editor changes them |
| A text book's edited text (FU26) | `content.md`, `editedText` in row and record | no | yes: a package file, `.editedText.json` |
| The originals setting in force at the last edit (FU29) | this device's preferences | no | yes: a key of `edits.json` and `origin.json` |
| Reading choice of an HTML book (`htmlReading`, FR67) | row, record | no | yes: shared value `htmlReading` |
| Web address and reload interval (FR69) | row, record (`webSource`) | register `source` | yes, as phase 2 builds it |
| What a server said of a web copy (validators, digest, check times, failures) | `webSource` | no | no: each device asks the server itself |
| `content.md`, `contentIndex.json`, counts, cache and reader versions, fingerprints | package, row, record | no | no: each device reads its own text |
| Copies Edit Text keeps (`content.md.edited-…`) | package | no | no: a device's safety copies of its own saves |
| Prepared speech (`cachedAudio/`) | package | no | no: a cache, made again |
| `filePath`, `tmbDirectoryName`, `sourceFilePath` | row, record | no | no: paths on one device |
| Playback started and stopped times | row, record | no | no for now: question 2 |
| Manual order | row, record | no | no for now: question 3 |
| Feed link, moved-to-library note | row, record | no | no: feed items are each device's downloads (FR56) |
| Record revision, `isNew`, transcript note | record | no | no: the record's own bookkeeping; the note follows the transcript |
| Removal marker, sync pointer | package | no | no: a device's own state |
| Kept on this device, In Cloud state, freed on purpose, open windows, sleep timers | preferences, memory | no | no: a device's own |

Not per-book, and so outside this work: pronunciation rules (global), a folder's listening options, a feed's options (registers since FR56), the library's views.

## What the inventory found

- The gaps are four: the reading choices (encoding, braille, and soon `htmlReading`), a text book's edited text, the originals setting, and the network rule.
- An audiobook's Edit Text already travels: the edit is taken into `transcript.json`, a traveling file.
- A book's own originals choice already travels, since `edits.json` and `origin.json` are files of the package.
  FU29 is only the case where the book has no choice of its own and follows each device's setting.
- Nothing per-book lives in config.json or in a sidecar outside the package, except what a device keeps for itself.
  So "migrate what lives outside the book" comes to two moves: the edited text into a traveling file, and the originals setting into the edit history.
- Not verified here: whether `BookExportModel` or `PhoneSession` keep a per-book choice in preferences that a listener would miss on the other device.
  The builder checks both and classifies what it finds.

## The rule, and its two carriers

One table, `BookDataTravel`, classifies every key of the row, every key of the record, and every file name of a package.
Each is `travels(by:)` or `staysOnDevice(reason:)`.
A classification test fails for a key or a file name the table lacks, so nobody adds per-book data without deciding.

The carriers exist already, and no third one is added:
1. A value of the row travels as a register.
2. A file of the package travels by B37's path.

A row value is not put in a package file, for four reasons:
- a file's version is taken whole, so two devices changing different choices of one book would need a merge of its own, where registers merge key by key already;
- a file waits for its upload and, on the other device, for Wi-Fi, where a register crosses with the next sync;
- a file needs the book downloaded, where a register reaches a placeholder too, so a book is first read with the right encoding;
- the registers already have the outbox (R3), the stamps, the baseline, and `SyncRowMerge`, which keeps a field the person changed meanwhile.

A file-shaped thing (the edited text, the originals record) is not put in a register: it is large or belongs to files that travel already.

## Shared values: the general register

A new key, `SyncKey.bookValue(UUID, name: String)`, written `bookValue/<book id>/<name>`.
An older TextMouth reads no such key and leaves its entries out, as it did with `feed/` keys.

`BookSharedValues.all` lists the values, one entry each: a name, the row keys it holds, whether a change means the text is read again, and a getter and a setter over `Book`.
Row keys that must never part are one value: `textEncoding` holds the encoding and its source, and `brailleTable` holds the table, its version, and its origin.
The projection, `SyncMerge.apply`, the applier's new-book rows, and `SyncRowMerge.mergeFields` each loop over `SyncBookValues.rowFields` today; each gains one loop over `BookSharedValues.all`.
So a later per-book choice costs one table entry and one classification line, and no other sync code.

Rules:
- A value that is nil is not projected, so the first sync after the upgrade stamps nothing for the thousands of books that have no choice (phase 2's `projectedValue` does the same).
- A value cleared (present in the baseline, absent now, the book still here) is recorded as null, and null applies as nil.
  This is one new case in `SyncMerge.changes`' "gone from the baseline" switch.
- A value the device can't use is not applied, as a voice a device lacks isn't (`availableVoiceIDs`): a `mac:` braille table on the iPhone, or an encoding or code its catalog doesn't know.
  The key stays unapplied and the row keeps its own value.
- After a value marked "reads the text again" is applied, the host sets `cacheFormatVersion` to nil, as `syncDidUpdateContent` does, so the next open reads the file with the new choice and moves the places by the words around them.
  A text holding the listener's edit is kept, as every automatic re-read keeps it (B12).
- The braille file code's record stands over a lagging row (`BrailleFileCodeRecord.standing`), so the applied row is saved with `saveBookInfo(for:asMerged:)`, which writes the record from the row.
  The builder checks that this save does not carry the older code forward.
- `joiningStamp` gives a shared value the lowest stamp, so a joining library's choices lose to the store's and win where nothing competes.

Both devices change one book: different values both stand; the same value takes the later stamp, as every register does.

## Phase 2's `source` register

Phase 2 (`feature/add-from-url-2-check`) adds `SyncBookField.source`, holding the address and the reload interval, and makes rows for scheduled web books from it (`webBooksToAdd`).
It stays a typed register: the applier needs it to make a row for a book with no content, which a named value can't say.
`BookDataTravel` classifies `webSource` as traveling by `source` for `address` and `reload`, with the server's answers staying on the device.
`htmlReading`, which phase 1 adds, becomes a shared value marked "reads the text again", with no change to phase 2's branch.
If phase 1 is not on main when this is built, the entry is added at the merge of main, and the classification test fails until it is.

## Edit Text's edits (FU26)

A text book's edit lives in `content.md`, which each device derives for itself, so the file can't simply travel.
The edit travels as one file of the package, `.editedText.json`:

    {"formatVersion": 1, "takenAt": "2026-11-30T20:00:00Z", "digest": "<cacheDigest>", "text": "<the whole content.md>"}

A dropped edit (Redo Text Extraction) is the same file with `"text": null` and the time of the drop.
The name is hidden because an older TextMouth takes any other unknown name for the book's own file (`isPackageContentName`).
One file, not a note beside a text, so a version never holds half of an edit.
For a book protected by a password the file is left out of the manifest with the other plain text (`withoutDerivedText`, FR41).

One step, `EditedTextTravel.reconcile(book)`, compares the device's state L with the file T.
L is the row's `editedText` while `content.md` still has its digest (`holdsTakenEdit`), and otherwise none.
- T absent, L an edit: write T from L.
- T a text with L's digest: nothing.
- T a text, L another edit: the later `takenAt` wins.
  When T wins, the device keeps its own text as a copy first (`keepCopy`), then takes T.
  When L wins, it writes T from L, and the next backup uploads it.
- T a text, L none: take T.
- T a drop, L an edit taken later: write T from L.
- T a drop, L an edit taken earlier: keep a copy, clear the edit in the row and the record, and mark the cache outdated, so the text is read from the file again.

Taking T: copy the present `content.md` aside as a `PlaceSnapshot`, write T's text over it, and run `BookTextEditSessions.check` with that snapshot.
The check parses, indexes, commits, and moves the places through `PlaceRelocator`, as an edit saved while TextMouth was closed is taken.
It gains one parameter, the edit's time, so the row records T's `takenAt` and not the time of the take; otherwise a device that took an old edit late would outrank a newer one.
A take that fails (the text doesn't parse here, the record is only in the cloud) leaves T in place and the device's text as it was, and the next reconcile tries again.
It never reads as a drop, because only Redo Text Extraction and Replace Existing write a drop, at the place they replace a taken edit, and only into a package that already holds the file (R1).

When it runs: in the backup's scan for each book not in use, before `StoreBackup.look`, and after an update or a fetch brought the file (`syncDidUpdateContent`, `syncDidFetch`).
Cost: one `stat` for a book with no file; the file itself is read only when its size or time differs from the last look, kept in memory by book.

Both devices edited the same book.
- Only one has a change waiting: B37 keeps the local file and uploads it; the other device reconciles, and the later `takenAt` wins there and goes up again.
- Both recorded versions: the later version wins whole (FU20); the device that lost reconciles its L against the winner's T the same way.
In every case the losing text is a kept copy on the device that wrote it, named `content.md.edited-<time>`, and a debug-log line says so.
The listener is told once, by an announcement, when a sync replaced text they edited here: one new `SyncWording` line.

## The originals setting (FU29)

`AudioEditHistory` and `BookOrigin.OriginalTake` each gain an optional `policyAtLastEdit`.
Saving audio edits, and saving a recording, write the device's global policy there.
`effectivePolicy` becomes `policyOverride ?? policyAtLastEdit ?? global`.
The files travel already, so every device's sweep follows the book.
A history without the key, as every book edited before this, follows each device's setting as before; nothing is migrated, since no device knows what another's setting was.
An older TextMouth ignores the key and drops it at its next write of the history, and then follows its own setting again.
Audio Info keeps saying "the setting" for a book with no choice of its own, and names the days the book carries.

## Sync Now and cellular data (FU27)

- A new device setting, `SyncPreferences.usesAnyConnection`, false by default, machine-local like the other space settings (R5).
- One function decides, and both call sites use it (`SyncCenter.finish` for `syncDidApply(mayDownload:)`, and `updateContents`):
  `NetworkPathReport.allowsDownloads(asked:anyConnection:)` is true on a satisfied path when it is neither expensive nor constrained, or when `asked`, or when `anyConnection` and not constrained.
- `asked` is true for a run whose reason is `.syncNow`.
  So Sync Now's changed books and new books use any connection, Low Data Mode included, as Download Now does.
- Under "Any connection, for everything", automatic syncing still waits in Low Data Mode: the recommended answer to FU27's question.
- `StoreRemoval`'s `mayDownload` follows the same function.
- Interface: one picker in the Sync section on both platforms (`SyncSettingsSection`, `PhoneSyncSettingsSection`), labelled "Automatic syncing uses", with "Wi-Fi only" and "Any connection".
  Its hint says Sync Now always uses any connection.
  Three or four new lines, each translated into the 24 languages, with VoiceOver reading label, value, and hint.

## Migration and older versions

- Shared values need no migration of files: the first record after the upgrade finds each non-nil choice new against the baseline.
  That first record of a shared value is stamped with `joiningStamp`, the lowest, and not with the time of the upgrade.
  Otherwise the device upgraded second would outrank a choice the listener made on the first one in between.
  Two devices that already differ settle on one by the stamps' tie-break (the device ID), the same on both.
- An edit made before the upgrade is written to `.editedText.json` by the first reconcile, with its own `takenAt`.
- An older TextMouth (0.6.3) fetches and keeps `.editedText.json` as a file it doesn't know, never takes it, and uploads it unchanged in its own versions.
  If its version without the file wins whole, the newer device's reconcile writes the file again.
- No key is added to library.json, config.json, or bookInfo.json (R5).
  `edits.json` and `origin.json` gain one optional key each, at the same layout version.

## Tests

- `BookDataTravelTests`: every name in `Book.knownKeyNames`, every key of `BookMetadata` and `BookState`, and every package file name TextMouth writes is classified; each shared value's row keys are classified as its own.
- `SyncSharedValueTests`, two devices: each value changed on one and read on the other; cleared; both changing different values; both changing the same; a value the device can't use; a placeholder; the text marked outdated; an older device's snapshot beside a newer one (`SyncOlderVersionsTests`).
- `EditedTextTravelTests`: each line of the reconcile table; places moved after a take; a protected book; a failed take tried again; a drop; both devices editing, with the copy kept.
- `SyncChangedContentTests`: the originals key travels and the sweep follows it.
- `SyncCenterTests`, `PhoneSyncSettingsTests`, `SyncSettingsSectionTests`: Sync Now on a costly path, automatic syncing on one, the setting on and off, Low Data Mode, and the control's label, value, and hint.

## Build order for the next agent

1. `BookDataTravel` and its test (no behaviour changes).
2. FU27, which is small and separate.
3. FU29.
4. Shared values (FU25), after posting on the board for `SyncInterfaces`, `SyncProjection`, and `SyncApplier`, which phase 2 also changes.
5. Edit Text's travel (FU26), last, since it is the one that can lose a listener's words.

## Questions for the user

1. Under "Any connection", should Low Data Mode still hold automatic syncing back? Recommended: yes.
2. Should "last played" times sync? Recommended: no; the place and "last opened" already do, and the times drive each device's own cleanup of downloads.
3. Should the manual order of a folder sync? Recommended: later, as its own feature, since it needs order keys as the reading list has.
4. When both devices edited one book's text, the later edit wins and the other is kept as a copy in the book's package on the device that wrote it. Fine? Recommended: yes.
5. Redo Text Extraction on one device drops the edit on the other too, keeping a copy there. Fine? Recommended: yes.
6. A braille book read with one of the Mac's own tables keeps the iPhone's table on the iPhone. Fine? Recommended: yes.
