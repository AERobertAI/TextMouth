# Library sync: books, platforms, moments, and the rules
<!-- id: library-sync-store; keys: FR43, placeholder, blobs, SyncFolderIO, moments, rules R1 to R9, StoreBackup, StoreFetch; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/SyncFolderIO.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

The second half of [Library sync: the folder, the outbox, and the merge](library-sync.md): how a book's files travel, how each platform reaches the folder, when sync runs, and the nine rules.

## Placeholders and the pointer
<!-- id: library-sync-placeholders; keys: In Cloud, .storeCopy.json, StorePointer, SyncPlaceholder, StoreBookStorage, orphan adoption; src: TextMouth/Services/SyncPlaceholder.swift, TextMouth/Services/Sync/StoreBookStorage.swift, TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/Services/Sync/SyncSpaceSettings.swift -->

A book another device added, and this one hasn't fetched, is a placeholder: a package holding only its bookInfo.json, made from the row the merge gave it, and `.storeCopy.json`, its pointer.
The pointer (`StorePointer`) names the store, the book's manifest, the manifest's `uploaded` copy, and each file with its digest, size, modification time, and whether it is `onThisDevice`.
`onThisDevice` false means that only the sync folder has the file.
A file marked true that the package lacks counts as away too: `StoreFetch.pointer(in:)` corrects it at each read (`StorePointer.markingMissingFilesAway`, B149, B203), so no version goes up without it, and a download brings it back.
Only what TextMouth itself deletes is a deletion that the book's next version uploads (B38).
Code that deletes a file inside a package says so right after, with `StoreFetch.noteDeleted(_:replacedBy:in:)`: the pointer's `deleted` then holds the file's path, with the path of the file that took its place, or an empty string.
A stop before the note leaves a file that comes back.

TextMouth 0.6.10 and earlier noted nothing, so an update can meet a book that one of them replaced or edited and had not sent (B235).
Only a pointer that such a version wrote last can hide one: the first pointer that a later version writes has `notesDeletions`, a key that 0.6.10 drops again, and from then on a file gone without a note was lost.
Without that key, `replacedUnnoted` looks for new files, which the pointer doesn't list yet, among those that the record names, or the index of a book of several tracks (`StoredBookRecord.openedFiles`).
Each must be here, or have been edited in its turn, and a missing file then counts as replaced, and is noted, in two cases:
- an audio file, when a new one has its name with another extension, as an edit or a conversion gives it, and took no other file's place: with two such files gone, neither counts;
- where no such edit shows, any file that the record and the index no longer name, a transcript or picture description included, when the book opens nothing that is as the pointer lists it (`StoreBackup.isAsRecorded`), as Replace Existing leaves a book.

Otherwise the file is away and a download brings it back: a loose file proves nothing, nor does an index that no longer names a track, since a save in the audio editor makes it afresh from the tracks that are here.

A note ends once its file is back, once the file that took its place is gone too, or once none of the book's own files is left.
Replace Existing, a saved audio edit, a conversion, the sweeps of kept originals, unused takes and stopped saves, podcast chapters set aside or put back, and the transcript's commands all note what they delete.
Its dot keeps it out of `isPackageContentName`, export, and an older TextMouth's search.
`SyncPlaceholder.make` writes it, writing the same files again after a crash changes nothing, and `SyncPlaceholder.isPlaceholder` is the question: a pointer, or a web marker (below), and the book's file not on this device.
`SyncPlaceholder.filesAreAway`, by which a row says In Cloud, also counts a book that lacks any of its files here (B149, B203).

So every file-level check reads a placeholder as a book not downloaded, and the cloud machinery is reused:
- `StoreBookStorage` is a `BookCloudStorage` over the live one: it answers `notDownloaded` for a placeholder and fetches it on `download(_:)`, keeping the state of a fetch under way or failed, which the package's own files can't say.
- A book's downloads fetch one at a time: each waits until the fetch before it has stopped, its work and not only its progress, then looks again, and fetches nothing when the files are here (B51, B52).
- So the row says In Cloud, Download Now and the reader's download view (with Cancel and Try Again) fetch it, and `MaintenanceFileAccess` leaves it alone.
- `BookCloudStates.showsCloudNotes` holds while sync is on.
- Orphan adoption keeps a placeholder (`orphanedBook`), and the path repair names its file in its package, as any book's.
- A book another device reloads from the web on a schedule has no copy in the store, so its placeholder holds only a web marker (`SyncPlaceholder.makeWebPackage`, `awaitsWebLoad`).
  Where `StoreFetch` would fetch files, the host fetches the book's address (`loadWebBookForSync`), with sync off too (B196); the row's `awaitsFirstLoad` says it is yet to be fetched (FR69).

A pointer is read only while sync is on (R1), but for Replace Existing, which hands it on with sync off too (B238): `SyncActivity.isOn` is readable from any thread.
After each sync the host records every book whose files are away (`SyncPlaceholder.filesAreAway`) as In Cloud, and stops that once they are back (`LibraryViewModel.syncDidApply`), since the cloud refresher runs only while a Mac Library window is open.
A book that lost files outside TextMouth, some or all (`StoreFetch.wereFilesDeleted`), also gets Remove Download's mark (`LibraryCloudCommands.leaveInCloud`), so under All books it stays in the cloud until it is opened or asked for.
Neither a kept book nor one whose download stopped part way gets the mark, so both download again.
A book whose whole package is gone gets its placeholder back ([what each device holds](library-sync-devices.md)).

## Copies that stay on one device
<!-- id: sync-kept-files; keys: Kept Copies, old manifests; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift -->

`StoreBackup` excludes files matching `PackageFileNames.isKeptCopy`.
`StoreFetch` filters both pointers and manifests so a full download from an older backup cannot install another device's kept files.

### A book whose own file has such a name
<!-- id: sync-reserved-content; keys: B135, reservedContent, content.md.edited, isKeptCopy, entriesToKeep, isNamedAsKeptHere, B141, cacheNamedSource; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Parsers/PackageFileNames.swift, TextMouth/Models/Sync/SyncInterfaces.swift -->

In an older package the book's own file can have a name like `content.md.edited-notes.txt` that matches the rule for kept copies.
It is the book, so it travels:
- a backup gives it the role `content` only when the library's row or the package's record names it (`StoreFetch.sourceName(in:recorded:)`), and throws `FilesAreAway` when the named file isn't in the listing or the package lists nothing;
- the manifest's role tells other devices, and the pointer's `reservedContent` keeps that through a file marked away (0.6.9 ignores the key);
- a name that is exactly a safety copy's, marker and time with no extension, is never taken for the book, whatever a manifest of 0.6.9 calls it (`isNamedAsKeptHere`).

0.6.9 downloads such a file without naming it in its record, and can leave it out of its own manifests.
An update never reads that as a deletion, and `StorePointer.entriesToKeep(besides:)` keeps the file's digest in every pointer written anew.
Without the digest an older file would pass for a change made here and go out over a newer one.

TextMouth 0.6.9 and 0.6.10 can take a new manifest without taking a change to `content.md.edited.txt`.
They can send either a revision or the earlier download as `content` along with an unrelated change.
When the row or record names such a file as the book's own, a new backup marks it with `cacheNamedSource`.
If an older writer sends different bytes and this device has checked its copy, `StoreFetch` saves the incoming file as a [kept download](#a-local-edit-during-a-download).
The next backup restores the checked copy once it is here.
If the writer leaves the file out, a device that removed its checked copy keeps the digest it needs to fetch the book again.
Remove Download keeps a checked copy's mark even where the store's manifest came from an older writer and lacks it.
The only book file a version lists is the book, unless this device knows its replacement.
A device that never had the file takes it too: an older backup may have left it out while it had a password.
An older TextMouth leaves a former file beside its replacement and lists both: `readManifest` takes the replacement alone, and later backups leave the former file out.
A book of several files, such as a DAISY book, keeps a file with such a name.

On upgrade the pointer can name the new manifest but still give the old digest, give the new digest with a zero time for a file missing from an earlier protected backup, or list no book file at all.
Before uploading, `needsSourceCheck(in:source:)` sends that book through the usual update even when the manifest names agree.
If the two versions disagree, `StoreUpdatePlan.make` asks whether the local bytes can be an older download (`mayBeOlder`):
- bytes the store doesn't hold were made here, since no blob is ever deleted, so they stay the book and the manifest's file becomes a kept download;
- bytes it holds, and any protected file, give way to the manifest's file and become the kept download.

An older backup can also leave a protected source out of its pointer entirely.
That device can't tell whether another one has removed the password since, so `back(up:)` sends the file without the mark.
A device with another edition keeps its own, saves the protected file as a kept download and sends its edition back.
Before installing a change under the same name, both an update and a full fetch save the differing local file as a kept download.

## Blobs, backup, and fetch
<!-- id: library-sync-blobs; keys: SHA-256, content-addressed, manifest, StoreBackup, StoreFetch, budget, staging, backup order; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Parsers/FileDigest.swift, TextMouth/Services/Sync/SyncCenter.swift -->

A book's files are copied into `Books/<book id>/` as blobs named by their SHA-256 (`StoreBackup.back(up:)`):
- each file is cloned into the device's `Staging/` first and hashed there, so the digest is of exactly the bytes copied, even if the book changes meanwhile; the clone is unlocked, since that of a file locked in Finder could be neither renamed nor deleted (B205);
- the locked copies that earlier versions left in `Staging/` and in the book's folder go at the book's next backup (`removeLockedCopies`): only a locked one, under such a copy's name, whose SHA-256 is that of a blob the package or the folder holds whole; any other stays;
- a blob already in the folder isn't copied again, and nothing is written over a file (R4), except a [damaged blob](library-sync.md#damaged-copies-in-the-sync-folder);
- the manifest, named by the SHA-256 of its own bytes, lists every file with its path, digest, blob, size, and role (content, record, other), and is written only when the traveling files' digests differ from the existing one's (`StoreBackup.travels`, below);
- the pointer lists every file before the first fetch, and marks one present only by its digest;
- a package holding a symbolic link isn't backed up;
- nor is one with a folder that can't be read, or that lacks a file which TextMouth didn't delete itself (B203), since what it lacks would pass for deleted on every device (B38);
- `cachedAudio`, and what a stopped save, audio edit or conversion left half-written, stay out of the manifest (`StoreBackup.isLeftOut`); every hidden name that begins with a UUID is one of these (`isHalfWritten`).
- Backup lists a top-level .apnx file with the role other, and fetch brings it with the book.
  `StoreManifest.contentPath` skips them even when an older manifest calls them content.
  `StoreUpdateOutcome.readsTextAgain(ofAudiobook:)` requests a new reading even when only the page file changed.

Which books go when, in `SyncCenter.backUpBooks`:
- text books first, then smaller first, ties by ID, so the order is the same every run;
- `StoreBackupBudget` limits what is copied but not yet evicted to 2 GB, or the free space less 1 GB when that is smaller; a book over the budget waits unless nothing is held, and then goes alone;
- the book's `content` waits for the drive to report the upload complete, unless the drive reports no upload state.
- a book backed up before is looked at again (`StoreBackup.look(at:)`, below), so its changes go up too;
- a book moved or replaced after the scan, or one that loses a file as it is copied, waits for the next run (B38);
- a book that can't be backed up for another reason is passed by for the launch, with a `SYNC_BACKUP` line.

`StoreFetch.fetch` fills a placeholder:
- each blob goes into `Staging/`, is checked against its SHA-256 and size, and is moved in once its bytes are on the disk (`SavedFile.flushAllToDisk`), so a package never holds a half file;
- a blob that doesn't match is `.damaged`, and what came of it is deleted at once;
- a manifest path must be plain names, never `..` or absolute (`StoreFetch.isSafe`), never the pointer's own name, and a blob named `<digest>.<ext>`;
- each blob has 60 seconds, counting only time stalled; a cancelled fetch stops between files and the pointer says what is here, so the next fetch goes on;
- each file is written at its manifest path, and the host sets the row's `filePath` (`syncDidFetch`), unless TextMouth has replaced the file of that name here (B235); the device's own record is kept;
- the row's name is the one an import gives, the file or folder at the top of the package, and for loose DAISY files the one that stands for the book (`StoreManifest.rowNames(in:)`);
- where several could open it, it is the one that opens on the device that made the version (`StoreManifest.opens`, `nameToOpen(in:)`, B237); 0.6.11 passes over the key and opens the first by name;
- the next scan mends a row that names a file no longer there (`nameMissed`);
- on the iPhone the package is left out of iCloud Backup.

A row never names a half-written EPUB that a stopped save left before 0.6.11 (`EPUBParser.withoutStrays`, B182).
Its name tells such a copy until the file is here, and then what it holds, since a listener's own edition can have such a name.

### A local edit during a download
<!-- id: store-interrupted-download; keys: kept download, pointer, digest; src: TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreBookStorage.swift -->

`StoreFetch` retains the previous digest until installation except for a [checked source](#a-book-whose-own-file-has-such-a-name), whose new digest lets a retry fetch the right file.
Matching an older blob in the store alone cannot prove that a file is safe to overwrite.
An ambiguous match is copied and both digests checked before replacement.
The digest in the kept download's name lets another update reuse the same copy.
A local change can remain in place for backup.
Installation checks ownership again and cannot recreate a package removed during the fetch.

### Files that a power cut damaged
<!-- id: store-damaged-files; keys: power cut, forced restart, empty file, only zeros, isEmptied, canBeRemnant, restoreRemnants, B174; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreRemoval.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Base/SavedFile.swift, TextMouthProductionTests/StoreBackupTests.swift, TextMouthProductionTests/StoreFetchTests.swift -->

A power cut can leave a file empty, cut short, or with zeros where its bytes never reached the disk.
Such a file is no change made here, so it never goes up over the good copies (B174).

- One that holds nothing, though the pointer has bytes for it and another digest (`StoreBackup.isEmptied`): `back(up:)` uploads nothing, marks it away in the pointer, and throws `FilesAreAway`.
  So the book downloads again or says In Cloud.
- One cut short: before a changed book goes up, `StoreFetch.restoreRemnants` looks at each changed file that shows lost blocks (`canBeRemnant`).
  Such a file is no newer than the pointer has it, and either ends with a block of 4,096 bytes or has its full length and a block of zeros.
  Only then is the store's copy fetched: a file made only of that copy's blocks and zeros (`isRemnant`) is put back, and any other goes up as a change.
- While it can't be compared, or the book is in use, the book waits (`UpdateDeferred`); if the store's copy is damaged too, the book is passed by for this launch.
- A book that no sync knows yet, and whose own files all hold nothing (`isEmptiedBook`), is passed by, so another device's good copy can still go up.
- A download or an update replaces such a file and keeps no copy of it, and Remove Download may free one though it differs from the manifest's.
- TextMouth before 0.6.11 sends an emptied file as a change: a device that knows the file with bytes keeps its own, and its next backup sends that again.

## A book's changed files
<!-- id: library-sync-changed-content; keys: B37, StoreBackup.travels, StoreUpdatePlan, StoreFetch.update, SyncContentUpdate, heldContents, StoreBackupLook, carryPointer; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/Services/DuplicateReplacement.swift -->

After a book's first copy its package can change, and the change travels as the book's next version.
`StoreBackup.travels(_:)` excludes kept copies, `bookInfo.json` (the device's own record), `content.md`, the content index and names beginning with `content.md.`.
For [the book's own file under such a name](#a-book-whose-own-file-has-such-a-name), the scan checks an older pointer entry against its manifest when the entry exists.
The book's own files, `descriptions.json` and a transcript travel.
A change to the text cache or record alone makes no version, so Redo Text Extraction uploads nothing.
A text book's Edit Text edit travels as `.editedText.json`, which `EditedTextTravel` writes from the device's content.md and reads back into it (FU26).
A book reloaded from the web on a schedule backs up and takes no files (`Book.staysOffSyncBackup`, FR69).

Backing up (`SyncCenter.scanBooksForBackup`):
- a book with a recorded `content` is looked at by `StoreBackup.look(at:)`, which compares each file's size and time with the pointer's and reads no file of an unchanged book; the result is `.unchanged`, `.changed`, or `.holdsAnotherVersion`;
- a book in use (`isBookBusyForSync`: open, edited, exported, transcribed, fetched) is looked at once it is free;
- `back(up:)` hashes only a file the pointer doesn't vouch for, and when no traveling file differs it names the pointer's manifest and uploads nothing;
- the pointer keeps naming the version the device holds until the new copy is recorded (`markUploaded`), with the times as they were before the copy, so an edit or a deletion made during the upload is found next time;
- a copy is recorded only while the book is still in the package it was made from, so one overtaken by Replace Existing or a move is dropped;
- the row's checksum and counts are read as the copy is made, since hours can have passed since the scan (B218);
- Replace Existing carries the pointer into the new package (`StoreFetch.carryPointer`), with sync off too, so its copy is that book's next version once sync is on (B238).
  Where a file besides the book's own is only in the cloud, or the book was never downloaded (`canCarry`), sync on refuses the replacement.
  Sync off makes it all the same, and [the pointer lists what is away](library-sync-devices.md#a-book-replaced-before-its-download).
  It leaves the old files' times behind, so the first backup reads the new copy's files even when name, size and time agree (B142).
  A copy of the old files can be recorded just as the new package takes their place.
  The new one then gets that version's pointer from the end of the upload, which looks again where the book is (`StoreBackup.handOn`).
  Without it, the next sync took that version for another device's and brought the old file back (B173).
  If the old package names another version by the time of the swap, the replacement stops and says that the book changed (`Preparation.isCurrent(for:)`).
  It drops the entry for a former `content.md.` file missing from that package.
  The row or record identifies the replacement even when its name and format both change.
  If a different revision arrives under the old name before the replacement is sent, or without the mark after that, it becomes a kept download and the row keeps naming the replacement.
  A marked file is the book its writer holds, so it takes an ordinary file's place, which becomes a kept download: the two can have been recorded at the same moment.
  After the first upload, the pointer can recover the replacement even if an older backup names only the previous file or omits a protected file altogether.
  When an older backup left a protected file out of the pointer, the file on disk tells the device to download the replacement.
  A device taking the replacement checks the new file before retiring the old one.
  It keeps the old file as a download only if its bytes match neither the checked earlier edition nor the replacement.

### Taking another device's version
<!-- id: library-sync-taking-content; keys: StoreUpdatePlan, StoreFetch.update, readManifest, heldContents, contentUpdates, capitals, dropped file; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

The baseline and the registers part ways here.
`SyncEngine.heldContents()` is the content from the baseline: the version this device uploaded or took.
`SyncProjection` is made from it, never from the winner, and `SyncMerge.apply(held:)` lists in `SyncApplication.contentUpdates` each held book whose winning manifest differs (`noteContentUpdate`), and each book of which the device knows no content, as a library restored from a backup.
A listed key stays out of `appliedKeys` until its files are here, so the baseline always says which version the device holds.

Taking it (`SyncCenter.updateContents`, `StoreFetch.update`, `StoreUpdatePlan.make`), for each book:
- it waits while the book is in use, while its own copy is queued or on its way up, while sync may not run, and while the files can't be fetched: offline, not downloaded, no room, or a path the download rule holds back (`mayDownload(asked:)`, under The moments);
- a file whose digest the pointer names stays; a changed file that is away stays away; a changed file this device also changed and has not uploaded is kept, and the backup then uploads the two together (`keptLocalChanges`); any other changed file is fetched, a dropped one removed;
- a version that names none of the book's own files deletes none, since an older TextMouth can upload one after someone deleted them (`readManifest`, B38);
- one without room when its turn comes waits for a later sync, and only the debug log says so (FU21);
- a name that differs only in capitals is one file on a Mac's volume, so that file is given its new name and never removed;
- of two files whose names differ only in capitals, a Mac takes one (`StoreManifest.split`), and the pointer's `unheld` keeps the other in every version made there (B176);
- a file that can't be looked at puts the update off, with nothing changed;
- every blob is checked in `Staging/` before anything in the package changes, `mayReplace` is asked again, the files move in, and the pointer is written last;
- the device's record is never touched, and a text book's text stays for the device to read again, which moves the saved places by the words around them; an audiobook takes the index too (`takesDerivedText`);
- `syncDidUpdateContent` then sets the row from the content (format, checksum, counts, the file's path) and marks a text book's cache outdated when its file or descriptions changed;
- where Replace Existing has given the book another package meanwhile, the next sync brings the version to that one (B227).

A row always has the checksum of the file it holds, also where another book has the same (`Book.takeFiles(of:)`, B218), or Find Duplicate Books would take it for a copy of the old file.

When two devices record versions before either sees the other's, the registers keep the later one whole (`SyncRegisters.merge`), and [the earlier one's book file is kept](#a-file-changed-on-two-devices-at-once).
`.holdsAnotherVersion` asks for an update before backup when an older TextMouth may have taken another device's record without its files.

### A file changed on two devices at once
<!-- id: library-sync-both-files-kept; keys: B161, madeFrom, madeHere, StoreManifest.fork, withoutRivals, keptBothFiles, conflict, Kept Copies; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Models/Sync/SyncWording.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift -->

A content register says which version is newest, not what it was made from, so the versions say it themselves (B161).
A manifest's `madeFrom` names the versions before it, the newest first, at most 100, and `beginning` after the book's first.
The pointer keeps the list of the version it names, and `madeHere` where this device made that version.

`StoreManifest.fork(named:from:)` finds that the incoming version and the one held here were made at the same time:
- the incoming one doesn't name the held one, and
- its list reaches back past it: both name an earlier version, or the list goes to `beginning`.

`StoreUpdatePlan.make` then keeps each of the book's own files that would go, as a kept download, unless the version both were made from had it: that one was replaced knowingly.
Where that version is damaged or not in the folder, each file that goes is kept.
Every device that holds such a file keeps it.
Of a file that Remove Download freed, only the device that made the version (`madeHere`) fetches a copy, since no device may have the file any more.

A change not uploaded yet needs no list, since the pointer already tells it from the version held.
The file here stays the book, the incoming one becomes the kept download, and the next backup sends the file here to every device.
Under two names the package would hold two books, so `withoutRivals` leaves the incoming file out and the row keeps its own.

Uploaded or not, what only this device's version changed stays, too (FU20).
`StorePointer.countingAsUnsent(since:wonBy:)` compares three lists: the version both were made from, the one here, and the later one.
A file the later version left as it was, and this one changed, added or deleted, counts as a change yet to go up, so the next version has both devices' work.
A file both changed goes to the later version, and the other is kept as above.
Without the version both were made from, the later one wins whole.
Where both versions still share a track of an audiobook, each side's new tracks join as before.

`StoreUpdateOutcome.keptBothFiles` has `syncDidUpdateContent` announce once where the other file is (`SyncWording.keptBothFiles`).
What [a pointer of an older TextMouth leaves unclear](#a-book-whose-own-file-has-such-a-name) is kept without that announcement, since there may have been only one change.
After a [stop](#a-stop-between-two-steps) before the last pointer write, the update that goes on from there announces it.
The copy is a whole file on that device, so nothing in the sync folder has to stay for it, and deleting it frees its space.

TextMouth 0.6.10 and earlier pass over both keys, and leave them out of what they write.
So a version from them is taken as an ordinary one, and a file it displaces is kept only where the change here wasn't uploaded yet.

### A stop between two steps
<!-- id: library-sync-after-a-stop; keys: B236, crash, quit, noteRecording; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift -->

`StoreFetch.update` first puts the pointer right after a stop (`afterStop`), so TextMouth's own files don't pass for a person's change (B236):
- `recording` names the version made here that is about to be recorded.
  It counts only if the version to take is that one or was made from it, and a download or an update clears it.
- `arriving` lists the files of another device's version on their way in, each known by its bytes, and whether both devices' files are kept.

TextMouth 0.6.11 and earlier drop both keys, and `unheld`, when they write the pointer.

### Dating an upload
<!-- id: library-sync-upload-stamps; keys: B136, beginBackup, AwaitingBook, finishUpload, recordContent, joiningStamp; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncEngine.swift -->

`SyncEngine.beginBackup` reserves one stamp before the scan.
Each `AwaitingBook` keeps it through copying and waiting for iCloud Drive.
A first copy whose pointer already names this store and book uses the joining stamp so a restored copy loses to a newer version.

At completion `finishUpload` checks that the engine is still current and the library still has the book.
In one actor turn `recordContent` rejects a different device's scan or a null `presence` and checks the content.
A first copy needs an empty content register.
A replacement needs its old manifest in both the winning register and the baseline.

Except for the joining copy, the entry takes the scan stamp even if the upload finishes days later.
A [removal](library-sync.md#book-removal-receipts) with a later stamp wins even when its change file arrives last.

## SyncFolderIO and each platform's folder access
<!-- id: library-sync-folder-access; keys: SyncFolderAccess, PlainSyncFolderAccess, PhoneSyncFolderAccess, NSFileCoordinator, bookmark, security scope, staged write; src: TextMouth/Services/Sync/SyncFolderIO.swift, TextMouth/Services/Sync/PlainSyncFolderAccess.swift, TextMouth/Platform/iOS/Services/PhoneSyncFolderAccess.swift, TextMouth/Services/Sync/SyncSeams.swift -->

The engine reaches the folder only through the `SyncFolderAccess` protocol (`withFolder`, `list`, `read`, `fetch`, `write`, `copyIn`, `uploadState`, `evictLocalCopy`, `sweepPartialFiles`).
`SyncFolderIO` is the work both platforms share, so the two never differ:
- a staged write: the file is made whole under a hidden `.partial-<uuid>` name and moved in, so a crash never leaves a half file under a final name, and `moveItem` never goes over a file;
- reads and copies through `NSFileCoordinator`, each call on a serial queue of its own at its caller's QoS (`runDetached`, `awaitDetached`), so a call stuck on iCloud Drive holds neither the engine nor a cooperative thread, and a busy process never starts one late (B39, B54);
- Compare Libraries' fetches start the same way (`LibraryCopyReader`);
- a call not begun at its limit (`coordinationLimit`, 30 seconds) is cancelled as `.folderBusy`, never `.notDownloaded`, and its body never runs once the caller has given up; a body already running gets one more limit (`CoordinatedCall`);
- `waitUntilHere`: it asks iCloud Drive for one file once, answers `.offline` at once when the network is gone, and gives up as `.notDownloaded` after a limit counting only time with no bytes arriving, so a long file that is arriving is never cancelled;
- the upload rule (`uploadState`): a folder with no sync flags reports nothing; where flags exist a missing upload flag means not yet; a quota error is `.failed(.outOfSpace)`; any other error is still uploading, never offline;
- `isDeleted`, which treats a folder in a trash or Recently Deleted as missing, and the sweep of `.partial-` files older than an hour, in the device's own folder at each exchange and in a book's folder at its backup (FU87).
  It goes by the date of their attributes, since a copy has the content's date of the file it copies.

The Mac's `PlainSyncFolderAccess` finds the folder from its bookmark (`DataDirectoryPreferences.makeBookmark`) and renews a stale one.
The iPhone's `PhoneSyncFolderAccess` wraps it with the picked folder's bookmark and its security scope, opened around each `withFolder`, and turns the system's errors into `SyncProblem`s; `TextMouthAppDelegate` installs it through `SyncFolderAccessFactory`.
The folder panel and the Files picker are each platform's own interface (`SyncSettingsSection`, `PhoneSyncSettingsSection`), over one `SyncSettingsModel` for the refusals, commands, and words.

## The moments
<!-- id: library-sync-moments; keys: SyncScheduler, SyncReason, launch, hourly, networkBack, afterChange, quit, NWPathMonitor; src: TextMouth/Services/Sync/SyncScheduler.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Feeds/NetworkReachability.swift -->

`SyncCenter.moment(_:)` takes a `SyncReason`: `launch`, `active`, `hourly`, `networkBack`, `afterChange`, `syncNow`, `background`, and `quit`.
`SyncScheduler` is a value with no timers: the center feeds it changes and path reports with their times, asks `nextDue`, and sleeps until `nextWake`; `SyncTiming` holds the constants.
- Launch: `LibraryViewModel` installs the center once it has the library (`install(host:dataDirectory:)`); sync turns on only where this data directory's `Sync/` holds this store's files and R6 holds.
- After a change: three minutes after the first change not yet sent, then at most every three minutes.
- Hourly: an hour after the last run ended, or after sync turned on.
- The network back: a satisfied path after one that wasn't, held 30 seconds, at most once in five minutes.
- Sync Now, and on the iPhone each activation after the first ([`PhoneSyncLifeCycle`](library-sync-devices.md#the-iphones-background-hold)).
- The iPhone to the background, and the Mac quitting: record and copy only, bounded at 20 and 2 seconds, reading nothing and applying nothing.

A refusal to start schedules another attempt after a minute (`SyncTiming.afterRefusal`).
`libraryWasReadAgain` requests a run after index recovery and renews the launch hold.
`applyAgain` carries an interrupted application into the next run.

One run at a time: a moment during a run is folded (`SyncCenter.folded`) into the one run that follows it.
A run records, renews a stale bookmark, opens the folder, reads `store.json` (expecting this store), copies the outbox, reads the upload states, reads other devices' files, merges, applies, saves, and lets the backup go on.

`NetworkReachability` keeps one `NWPathMonitor`, whose reports carry `isExpensive` and `isConstrained`.
An expensive or constrained path changes no write: writes are local and iCloud Drive decides when to upload.
It does stop downloads nobody asked for (`NetworkPathReport.allowsDownloads(asked:anyConnection:)`, [after a sync](library-sync-devices.md#keep-on-all-devices-and-the-downloads-after-a-sync)) and adds the cellular hint to a stalled fetch (`SyncActivity.pathIsCostly`).
- Sync Now's downloads count as asked (`SyncCenter.mayDownload(asked:)`), so they use any connection, as Download Now and opening a book do.
- Any other run waits for a path that is neither expensive nor constrained, unless this device's setting "Automatic syncing uses: Any connection" (`SyncPreferences.usesAnyConnection`, never in config.json) lets it use cellular data.
  Low Data Mode holds it back either way, and nothing starts before the first path report unless asked.

## The rules R1 to R9
<!-- id: library-sync-rules; keys: R1 to R9, inert, outbox first, one writer, SyncLaunchHold, massRemovalLimit, SyncWording; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncFolderIO.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncWording.swift, TextMouthProductionTests/OnDiskContractTests.swift -->

Each rule has a test in the branch that first needed it.
- R1, inert until set up:
  - `SyncCenter.install` activates only with a stored bookmark and store ID, and `moment`, `libraryDidChange`, and `syncNow` return while `status.isOn` is false;
  - `StoreBookStorage` reads no pointer while `SyncActivity.isOn` is false;
  - the menu items, the Keep commands, and the iPhone's action show only while sync is on.
  Tested by `SyncCenterTests.testInertUntilSetUp`.
- R2, the library never waits: `SyncEngine` is an actor opened off the main actor; every coordinated call has a limit (`SyncFolderIO.coordinationLimit`, the reader's `SyncReadLimits`, `waitUntilHere`); offline is an ordinary state.
- R3, the outbox first: `SyncEngine.append` writes the outbox file before the registers or the baseline, and nothing is copied that isn't in the outbox.
- R4, one writer per file: `stagedPlace` never goes over a file; `store.json` is made only by `SyncFolder.create`; only `device.json` and a damaged blob are written with `replacing: true`; other blobs, manifests, change files, and snapshots are written once.
- R5, no new key in library.json, config.json, bookInfo.json, or a feed's record: `OnDiskContractTests` key sets pass unchanged; Keep on All Devices, a book's content, and a feed's synced fields live in the registers.
- R6, a local library and an iCloud Drive folder: `SyncCenter.requireLocalLibrary` and `requireICloudDrive` refuse otherwise, and `SyncSettingsModel.refusal` says so before anything is made.
  Both judge with `SyncCenterEnvironment.liveLocate` (a folder under `Library/Mobile Documents/` is iCloud Drive by its path, else the file system's word), on the Mac and the iPhone, never through `CloudServices.itemStatus`, which stays the placeholder on an iPhone (B40).
- R7, a removal crosses only when a person made it in a running TextMouth:
  `SyncLaunchHold` holds absences at launch or an index reread, checking feeds separately once available.
  After the first apply, the baseline forgets rows still missing except for [books awaiting confirmation](library-sync.md#holding-a-large-removal).
  A missing book alone never authorizes removal, even after launch.
  Both apps require a [local receipt](library-sync.md#book-removal-receipts).
- R8, iCloud decides: TextMouth never forces an upload, and asks for a download only of the file it is about to read; it reads upload states at moments and during a fetch.
- R9, everything spoken: every state, refusal, and result is a `SyncWording` line, pinned by `SyncWordingTests`, and translated into every interface language before its branch merges.
