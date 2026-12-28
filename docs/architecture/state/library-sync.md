# Library sync: the folder, the outbox, and the merge
<!-- id: library-sync; keys: FR43, sync, iCloud Drive, TextMouth Sync, SyncCenter, SyncEngine, registers; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncInterfaces.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

FR43 keeps one library the same on the Mac and the iPhone through a TextMouth Sync folder in iCloud Drive.
Each device keeps its whole library on its own disk and records its changes; unlike a version control system, the folder keeps each value's latest change, not a history.
research/CLOUD-SYNC-BUILD-PLAN-2026-11-25.md is the design, and where it and the code differ, the code wins.
This page is the model: files, outbox, clock, merge, and saves.
[Library sync: books, platforms, and the rules](library-sync-store.md) and [what each device holds](library-sync-devices.md) are the rest.
What a person hears is in [Syncing your library between your devices](../../user/syncing-your-library.md), and the tests are in [Testing library sync](../../developer/testing-sync.md).

The parts, all under TextMouth/Services/Sync/ and TextMouth/Models/Sync/:
- `SyncCenter`, on the main actor, is the app's one sync: its status, its timers, and its runs.
- `SyncEngine`, an actor, owns the device's files, the outbox, the registers, and the exchange with the folder; the library never waits on it.
- `SyncMerge`, `SyncRegisters`, `SyncProjection`, and `SyncFolderPlan` are pure: no file, no clock, no randomness.
- `SyncLibraryHost`, which `LibraryViewModel` conforms to on both platforms, is how a merge reaches the library (`LibraryViewModel+Sync.swift`).

## The sync folder
<!-- id: library-sync-folder-layout; keys: store.json, Devices, Books, device.json, SyncNames, formatVersion; src: TextMouth/Services/Sync/SyncNames.swift, TextMouth/Services/Sync/SyncFolder.swift, TextMouth/Models/Sync/SyncFormats.swift -->

```
TextMouth Sync/store.json
TextMouth Sync/Books/<book id>/<sha256>.<ext>, <sha256>.manifest.json
TextMouth Sync/Devices/<device id>/device.json, <seq>.changes.json, <seq>.snapshot.json
```

- `SyncNames` holds the names, pinned by `OnDiskContractTests`: lower-case UUIDs and digests, a 12-digit `seq`, extensions of 1 to 8 of `a-z0-9` or `bin`, and plain folders, since iCloud Drive syncs a package as one item.
- `store.json` names the store (`storeID`, `createdBy`, `createdByVersion`) and is made once, only by `SyncFolder.create`, in a folder Set Up Sync just made.
  Join waits 60 seconds for it (`waitForStore`) and never makes one.
- Every file is JSON with sorted keys and dates to the second, `formatVersion` 1 (`SyncFormats`), so one value is always the same bytes.
  A file of a higher version is left alone, and `SyncProblem.laterVersion` is said as "a later TextMouth".
- A change file that doesn't decode, or holds other than `count` entries, is not here yet.
  An entry whose key a later TextMouth added is left out of `entries` but counts toward `count`.
- A snapshot holds every value its device knows, so any device's newest snapshot rebuilds the shared state.
- `device.json` is the one file replaced in place, besides a [damaged copy](#damaged-copies-in-the-sync-folder): the device's name, platform, app version, `lastSeq`, and the time it published.
- A manifest lists a book's files and blobs without a date, and leaves out the pointer, Finder's debris, `cachedAudio`, and the removal marker; a bookInfo.json change alone makes no new manifest.

### Damaged copies in the sync folder
<!-- id: store-damaged-copies; keys: B259, FU80, sendDamagedFilesAgain, manifestAgain, damageLookDue, doubtful blob, size 0, evicted; src: TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/PlainSyncFolderAccess.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouthProductionTests/StoreBackupTests.swift, TextMouthProductionTests/SyncChangedContentTests.swift -->

A backup skips each blob whose name is in the folder, so one that was damaged there would stay so.
The manifest is looked at first: the pointer makes its bytes again, and only bytes with the SHA-256 in its name take its place (`manifestAgain`).
`StoreBackup.sendDamagedFilesAgain` looks at the blobs of each book, one that is open too, once the books with something new are copied:
- a listed size that differs from the pointer's raises a doubt; no size raises none, nor does a blob on its way up;
- `PlainSyncFolderAccess.list` gives no size for a stand-in, nor for a file in the cloud whose size is 0, as iCloud Drive can report for one it evicted;
- the device's own file must be as the pointer records it, with the SHA-256 that names the blob;
- only then is the blob downloaded and checked, and replaced in one step if its bytes are wrong;
- the first blob that was whole after all ends the look: the listed sizes can't be relied on then, and each doubt would cost a download.

`SyncCenter` looks with the first backup after launch and after each Sync Now, since a look lists every book's folder.
One that met a blob it couldn't read or replace is due again after ten minutes, then twenty, and so on up to a day (`pause(afterFailures:)`).

A blob altered at its full length isn't found, nor one of size 0 that is only in the cloud.

## The device's own files
<!-- id: library-sync-device-files; keys: Sync folder, device.json, clock.json, cursors.json, registers.json, baseline.json, installID, incarnation; src: TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncPreferences.swift, TextMouth/Services/TextMouthPaths.swift -->

In `Sync/<store id>/` of the data directory (`TextMouthPaths.syncDir`), on the device's own disk and never in iCloud Drive:
- `device.json` (`deviceID`, `incarnation`, `installID`, `lastSeq`, and when the last snapshot was made), `clock.json`, and `cursors.json`, each other device's last `seq` merged;
- `registers.json`, every key's winning entry, with `throughSeq`, the last outbox file in it;
- `baseline.json`, the library's values as last recorded or applied, and the number of [the library.json beside it](#an-older-libraryjson);
- `Removals/`, one [book removal receipt](#book-removal-receipts) per request, named by its UUID.
- `Outbox/`, with `outbox.json` giving each file's state, and `Staging/`, where files are made whole before they move.

Writes are atomic.
A missing or undecodable file reads as nothing.
`SyncPreferences` keeps the folder's bookmark, the store's ID, and the install's ID in the process's preferences, like `DataDirectoryPreferences`.

A device's ID is made when its library joins, so two libraries on one Mac are two devices.
A library restored onto another install (another `installID`), or a copy that finds another writer's file under a `seq` it numbered itself, takes a new identity: the old outbox is set aside, never adopted and never deleted, and a snapshot is published (`SyncEngine.takeNewIdentity`).

`SyncOwnList` keeps unknown entries of registers.json and baseline.json for the next write.
Snapshots omit them until a version understands them.

### An older library.json
<!-- id: library-sync-older-index; keys: B120, indexNumber, backup, Time Machine, LibraryLoadResult.older, IndexMemory; src: TextMouth/Models/Library.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift -->

A library.json put back from a backup differs from the baseline, so the next recording would send its values as the listener's newest.
`SyncEngine.saveBaseline` therefore notes the `indexNumber` that this process last read, wrote or tried to write.
A write that failed counts too, since what is recorded after it is newer than the file.

`LibraryPersistenceService.load` takes an index with a smaller number, or with none, for older (`.older`) and makes the library again:
- the rows from the packages' records, as for an index that is gone; a package whose record can't be read keeps the copy's row;
- the folders and the Reading List from the baseline (`SyncProjection.restoringArrangement(ofOlder:)`);
- from the copy only what neither holds: sort settings, folders' listening options, feed items on the list, and [rows this TextMouth can't read](library-index.md#rows-this-textmouth-cannot-read).

An index taken for older by mistake costs only that rebuild.
`load` doesn't save it: a save before launch's repair would clear the [checkpoint journal](library-index.md#who-may-write-the-library), so `loadLibraryIndex` saves after it.
Neither a baseline without a number, from before 0.6.19, nor sync that is off, nor a library in a cloud folder makes an index older.

## The outbox
<!-- id: library-sync-outbox; keys: Outbox, outbox.json, written, copied, uploaded, retireUploaded, offline, unconfirmedStay; src: TextMouth/Services/Sync/SyncOutbox.swift, TextMouth/Services/Sync/SyncEngine.swift -->

A change leaves its device only through the outbox.
1. The recorder writes each batch of stamped entries to `Outbox/<seq>.changes.json`, atomically, and then saves the clock, the registers, and the baseline.
2. Each run that reaches the folder copies every outbox file still `written`, or `copied` but now missing there, into `Devices/<id>/`.
   The copy is local, needs no network, and iCloud Drive uploads it when it can.
   A file already there with the outbox's bytes is left alone; one with other bytes is another writer's (`SyncOutboxConflict`).
3. The run reads each copy's upload state (`SyncFolderAccess.uploadState`, from the ubiquitous-item upload keys): `uploaded`, `uploading`, `failed`, or `notReported`.
4. A file leaves the outbox once it and a later snapshot have uploaded (`retireUploaded`); a copy the drive never reports on goes a week after it was copied.
5. Where no upload state is reported, a copy counts as sent, not uploaded.
6. `pendingChanges` is the entries of every change file whose copy hasn't uploaded; snapshots hold no new change.

A file sent again keeps its name and bytes, and an entry merged twice changes nothing: nothing is lost or doubled.
After a crash, outbox files past `throughSeq` go back into the registers when the engine opens, and a change in library.json that is in no outbox file is found by the next recording.
A snapshot is due for a new device, after 100 files, or after a day.

## Stamps and the clock
<!-- id: library-sync-stamps-clock; keys: hybrid logical clock, HLC, SyncStamp, SyncClock, maximumAhead, joiningStamp; src: TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Services/Sync/SyncEngine.swift -->

An entry is a value and its `SyncStamp`: wall-clock milliseconds, a counter, and the device ID, compared in that order (a hybrid logical clock).
Any two stamps are ordered alike on every device.

`SyncClock.next(at:)` takes the later of the last stamp and the clock, so a clock set back never dates a change before an earlier one.
`observe` moves the clock past each stamp merged, but refuses one more than a day ahead of the clock (`maximumAhead`): it is merged and the clock doesn't follow, so one device with a wrong clock can't freeze the others, and a `SYNC_RUN` line counts the refused.

A device's first record in a store (a joining, restored, or copied library) is stamped with `SyncMerge.joiningStamp`, as old as its values are, so they lose to what the store holds already.

A missing baseline also calls for the joining stamp.
`checkpointStamp` dates a reading place by the visit.
It also puts every change of a value this device had, removals too, right after that value's stamp, however far ahead that one's clock was; otherwise the older value would undo the change at the next merge.
A bookmark or a list of skipped headings can also move by itself (`SyncValueCoding.canMove`), and a move comes right after the entry too.
So a person's change of one leaves room for 1,024 moves (`SyncStamp.nextChoice`, B278).
Nothing else has that room: a book removed on one device would come back for its mere opening on another before.
A removal that has to follow such an entry goes four steps past it (`SyncStamp.nextRemoval`, B285), so up to three edits of the audio on another device can't undo it.
It goes as far past a reading place, which an edit moves too, and past a title, an author, or a detail that a launch reads anew from the book's file (`SyncKey.isReadFromFile`, B295).
It goes no further, so that some minutes of listening on another device still bring the book back.
`latestStamp(answeredBy:)` puts a merge's repair just after what it answers so later choices can still win.

## Keys, registers, and merging
<!-- id: library-sync-registers-merge; keys: SyncKey, SyncRegisters, SyncEntry, byHand, removal mark, SyncOrderKey, SyncFolderPlan, commutative; src: TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncOrderKey.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Models/Sync/SyncFeedValues.swift, TextMouth/Services/Feeds/FeedCenter+Sync.swift -->

A `SyncKey` is one register of the shared state, written as a line of text: `book/<id>/<field>`, `bookValue/<book id>/<name>`, `bookmark/<book id>/<id>`, `folder/<id>/<field>`, `readingList/<book id>`, `readingListOption/<option>`, `feed/<id>/<field>`, and `feedSeen/<address>/<item>`.
- A book has `presence`, `content` (the uploaded manifest, with what a device lacking the book makes its row from), its details, `folder`, its settings, `position`, `skippedHeadings`, `lastOpened`, `keep`, and, for a book added from a web address, `source`.
- `source` (`SyncSourceValue`) holds the address, the path within an archive (`WebSource.archiveMember`) and the reload hours (`WebSource.reloadHours`).
  A book added any other way records none (`SyncBookValues.projectedValue`), and a null never takes a record away.
  A device lacking a book whose `reload` is set makes its row from the registers (`scheduledSource`), marks it `awaitsFirstLoad`, and fetches the address itself, since such a book's files stay off the backup.
  Of two new books of one address and the same archive path the older, then the lower ID, is added (`SyncApplication.webBooksToAdd`).
  A changed book's `content` is applied only once its files are here (see [a book's changed files](library-sync-store.md)).
- A bookmark merges one by one, keeping both devices' additions; its `number` is not synced, since removals renumber.
- Two positions or bookmarks with words that differ only in chapter and offset are one value (`SyncValueCoding.isSame`, B197): each device counts in its own version of the text, and would otherwise answer the other for ever.
  Skipped headings compare by their words (`SyncSkippedHeadingsValue.skipsTheSame(as:)`, B211), and a bookmark moved by a text or audio edit keeps the age of the listener's last change (B212).
- A folder has `presence`, `name`, and `parent` by ID, where the library's paths name folders.
- A feed has `presence`, `address`, `subscribed`, `folder` (the library folder's ID), `unsubscribed`, and its own `itemPolicy`, `deleteAfterPlayed`, and `listening` choices (`SyncFeedField`, `SyncFeedValues`).
  A refresh's reading (title, items, fetch state) is no key, so a refresh records nothing.
  Downloads stay on each device, and a device lacking the feed makes its record from `address`, `subscribed`, and `folder`.
- A folder, a feed, and the Reading List have `speechPlayback` and `audioPlayback` too, [a voice, speed, and pitch of their own](voices.md#a-places-own-voice-speed-and-pitch) (FR23).
- `feedSeen` holds the digests of a feed's address and of an item a device has seen in it, never a title, so that no other device tells of it as new (FR99).
- Left out: feed items and their places, the global feed settings, a folder's listening options, `Library.unreadableRows`, the manual order, playback times, and what a device keeps for itself.

`SyncRegisters.merge` keeps each key's highest `SyncEntry`: a `byHand` entry (`HandEdits`) first, then the later stamp, then the values' text, so every device picks the same one.
So any order of merging gives the same registers, merging twice changes nothing, and a re-read of a file never replaces a person's edit.
A null value is a removal mark; a book or folder is removed when its mark is later than all its other entries, so a later change elsewhere brings it back.

A feed merges like a book: `SyncMerge.apply` returns a `SyncFeedApplication` beside the library's changes, and `FeedCenter.applySync` carries it out through the feed store and Delete Feed.
Folders apply first, then books, then feeds, so a new feed's folder is there when it lands; a feed waits, keys unapplied, until its `address`, `subscribed`, and `folder` have arrived and its folder is live.
Two feeds of one address (`FeedAddress.comparisonKey`) subscribed apart stay one on each device: a device adds no feed whose address it holds, and a Delete Feed reaches every copy of the address.
[Deleting a feed](feeds.md#deleting-a-feed) from another device waits for a later sync if any download is busy, uses this device's Trash setting and leaves the library folder to its own keys.

The reading list sorts by key, then ID.
`withFeedItemsInPlace` keeps local feed items after the books they followed.
`waitForMissingDestinations` defers a folder move until its parent or surviving folder arrives.
A folded folder keeps local listening options under the survivor's ID and sort settings follow the move.
`SyncOrderKey` makes a key between two neighbours, only for a moved book, so an addition on one device and a move on another both stand.
`SyncFolderPlan` walks the folders by parent ID, the same on every device:
- a removed parent's children go to its nearest live ancestor;
- a cycle is cut at its latest parent change, to the top;
- a folder deeper than `BookFolder.maxDepth` rises to it;
- two live folders of one name under one parent fold into the older, the applier recording the moves and the removal.

## A book's data and its shared values
<!-- id: library-sync-book-data; keys: BookDataTravel, BookSharedValues, bookValue, FU25, textEncoding, EditedTextTravel, policyAtLastEdit; src: TextMouth/Models/Sync/BookDataTravel.swift, TextMouth/Models/Sync/BookSharedValues.swift, TextMouth/Services/Sync/EditedTextTravel.swift, TextMouth/Models/AudioOriginalPolicy.swift, research/SYNC-BOOK-DATA-2026-11-30.md -->

`BookDataTravel` is the one table of what travels and what stays: every key of a library row, of a package's record, and every file at the top of a package has a verdict: a `Carrier` (a typed register, the bookmarks, a shared value, the content, or the files), or a reason to stay.
A reason is a path, a cache each device makes again, or this device's own history.
A key or file the table does not name fails `BookDataTravelTests`, so no one adds per-book data without deciding.
- A shared value is a choice with no typed field: the key `bookValue/<book id>/<name>`, listed in `BookSharedValues.all`: `textEncoding`, `brailleTable`, `brailleFileCode`, `htmlReading` and `tableReading`.
  A book that holds none projects no key.
  A name this TextMouth does not know is kept in the registers and applied to nothing, as a later TextMouth's.
- A book new to a device takes the winners as its first reading (`setSharedValues`).
  A book this device has read is read again with a person's choice (`SyncApplication.sharedValueUpdates`, `SyncLibraryHost.syncApplySharedValue`, through `readTextAgain`); an import's guess changes no book already read, and a value this device can't use leaves the book as it is.
  [Column names before table cells](table-column-names.md) never replace a text edited on this device, and a book being edited waits.
  The key is applied only once the book follows it, and a busy book is tried at the next sync.
  A re-read that failed for a passing reason, such as a full disk (B93), retries after 10 minutes, then 20, up to a day, or at once with Sync Now.
  A device's first recording of its books stamps no shared value as a fresh choice (`hasRecordedSharedValues`).
- Edit Text's edit travels as the file `.editedText.json` (`EditedTextEnvelope`: the whole text, its digest, when it was taken, and the edits it was written over; a drop when Redo Text Extraction or a re-read in another encoding replaced it).
  `EditedTextTravel.reconcile` writes the file from an edit made here or takes another device's through the check that moves the book's places by their words; text written here and unsaved to the file is kept beside content.md as a copy first, so sync never replaces it unseen.
  A text that a sync brought here needs no copy where the next edit was written over it (`isContinued`), so a device that only takes edits keeps none.
  The later edit wins, and one made here is always dated after what traveled here before it, so a wrong clock never brings the older text back (`time(in:now:)`).
  An audiobook's edit is in its transcript, which travels already.
- `AudioEditHistory.policyAtLastEdit` travels with the edit history.
  `AudioOriginalPolicy.effective` takes the book's own choice first, then the saved policy.
  [Older books without either](audio-edits.md#the-originals-and-the-original-policy) keep their originals while joined to a sync store.

## Where children land after a folder deletion
<!-- id: library-sync-automatic-landings; keys: automaticLandings, SyncFolderPlan, parent, move, B133; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncProjection.swift -->

Deleting a folder can move a book or subfolder without anyone choosing a new destination.
Before the baseline forgets the old parents, `SyncEngine.automaticLandings` follows them up through folders absent from the current projection.
It checks absence even when the launch hold protects the missing folder after a restart.
If the destination is the nearest surviving ancestor or the root reached that way, only the baseline takes the move.
Sending it as a fresh edit could outweigh another device's removal of the child.
A move to a different destination still travels.

## Book removal receipts
<!-- id: library-sync-removal-receipts; keys: B136, B212, Removals, followingWhatWasHere, followingItsRow, Recently Deleted, presence, removalIDs; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/RecentlyDeletedBooks.swift -->

With sync active and a device identity on disk, `SyncCenter.removing` asks for a local receipt before each book removal, including books removed with a folder.
So it does while a launch still looks whether the library may sync (`SyncCenter.installing`, B228).
Each question about a removal asks `maySendRemovals(from:)`, which is true just when a receipt would be written, and not `status.isOn`, which is false until then (B314).
A removal from sync already has a stamp and makes no new sync receipt.
Neither does that of a book whose [package another row names](shared-packages.md#with-sync-on).
On iPhone, Recently Deleted keeps its own separate receipts for the packages.
On a syncing Mac, `saveRemoval` waits for the index write before the local command returns.

`SyncLocalFiles.removing` dates the request with the saved clock and writes it atomically.
A failed removal discards the receipt.
If the first write fails, removal still proceeds and a successful removal gets one more write attempt.
If both writes fail, the debug log records a `SYNC_RUN` warning and sync sends no removal.

`SyncCenter` takes the request IDs with the library on the main actor.
A separate ID per request keeps an earlier recording from clearing a second removal of the same book.
Both apps pass a set even when empty, so `SyncEngine.record` discards all book removals inferred from missing rows.
It accepts a receipt only when the filename, device ID and incarnation match.
The full library baseline must show the book present, the projection must lack it and its ID must be absent from `unreadableBookIDs`.

For each eligible book the latest request supplies the stamp for the usual null `presence` entry.
`followingWhatWasHere` moves that stamp past the entries this device wrote for the book, such as a place recorded while removal was under way, and past every value its baseline holds.
A device whose clock is over a day ahead gives such values stamps that no other clock follows, so without this its books would come back.
How far past an entry it goes depends on the key ([stamps](#stamps-and-the-clock)).
At launch a newer live `presence` keeps a leftover receipt at its original time so a recovery still wins, unless that `presence` is over a day ahead of the request.
A later change on another device can still bring back a book.
After recording succeeds the engine retires the receipts it read, including those for books still present, except for [held removals](#holding-a-large-removal).
An interrupted append leaves the receipts for the next run.

## Holding a large removal
<!-- id: library-sync-holding-removals; keys: massRemovalLimit, heldBookIDs, awaitingConfirmation, Sync Now, Stop Syncing, B136; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift -->

`massRemoval` counts books and feeds separately against their baseline counts.
It holds more than 20 removals in one recording, or more than half when the baseline has at least four of that kind.
Copies of a feed at the same address follow the original deletion and do not count towards the limit.

Only book receipts carry a `held` flag across launches.
An earlier batch stays held even if some books return, and its removals do not count towards the next batch.
A later single removal can therefore go through.
`heldBookIDs` contains only books with eligible receipts.
`SyncLaunchHold.settle` preserves their baseline entries for confirmation.
`SyncMerge.apply` passes over those IDs when adding books, so neither a placeholder, a scheduled web book nor a return from Recently Deleted undoes the hold.

Sync Now confirms only the keys held at the press (`heldKeys`), for that run alone.
The run reads the other devices first, then records the removals and sends them, since an older choice made on a clock days ahead could otherwise bring a book back.
If that read had a problem (`SyncCenter.problem(of:)`), they stay held and Sync Now says why (`outcomeLine`).
Confirmed book removals take fresh stamps when recorded so reading on another device during the wait does not undo them.
They, and the removals of folders and feeds, follow every entry the registers hold for the row (`followingItsRow`).
Stop Syncing discards the held book receipts.
Joining the same store again lets the merge put back books still available there.

## Recording and applying
<!-- id: library-sync-record-apply; keys: SyncRecorder, SyncMerge.changes, baseline, applySync, performLibraryTransition, SyncRowMerge, SyncLibraryHost; src: TextMouth/Services/Sync/SyncRecorder.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/Sync/SyncPlaybackValues.swift -->

Every writer changes `LibraryViewModel.library`, whose `didSet` calls `SyncCenter.libraryDidChange`, so no writer is wired by hand and both platforms are covered.
`SyncRecorder` runs `SyncEngine.record` 2 seconds after the last change (a burst of checkpoints is one recording), before each merge, as the iPhone goes to the background, and as the Mac quits.
Recording waits for a merge to finish and then takes changes made during it.

A feed's change reaches the recorder through `LibraryViewModel.followFeedsForSync`: it watches the store's synced values, so a refresh, which changes none, schedules nothing.
[Delete Feed…](feeds.md#deleting-a-feed) keeps the feed in the sync projection until its record is gone from disk.
Applying feed changes waits for the store to flush.
Keys for `unsavedFeedIDs` wait for a later sync, including an unsubscribe.
Until `FeedStore.canSyncRecords`, `syncFeeds` is nil and no feed key is recorded or applied, so a launch never reads as every feed removed.

`record` makes the library's `SyncProjection`, with each book's content as the device holds it (`heldContents()`), and compares it with `baseline.json`, skipping books equal to their baseline, and stamps changes to send.
At launch and after an index reread, `SyncLaunchHold` protects missing books, folders and feeds ([R7](library-sync-store.md#the-rules-r1-to-r9)).
It holds [a place's own voice, speed, and pitch](voices.md#a-places-own-voice-speed-and-pitch) in the same way (`SyncProjection.holdsPlaceWithout(_:)`), since an index or a feed's record that an older TextMouth saved lacks them, and they would go out as switched off.

`changesOfAMerge` keeps a crash after an index save but before a baseline write from turning applied changes into new edits.
`leavesListAlone` protects unreadable Reading List data, and starting a new list over unreadable data sends no deletions.

Applying a merge, on the main actor:
1. The engine records the library as it is, and `SyncMerge.apply` works the merge out from it: rows changed, books to add and remove, whether packages move, and the held books whose files another device changed (`contentUpdates`).
2. A book the merge adds that this iPhone had removed comes back from Recently Deleted with its own files (`returnRemovedBooks`), and the merge is made again from its row.
   Recovering a book by hand records its values as old as they are, so what another device changed meanwhile wins.
3. `LibraryViewModel.applySync` makes a placeholder for each other new book, off the main thread, and changes folders and moves packages first, through `performLibraryTransition`.
4. It then sets each field the merge changed onto the library as it is now, only where the person has not changed it since (`SyncRowMerge`); a row with such a field is left alone and offered again at the next sync.
5. Records are written by `LibraryPersistenceService.saveBookInfo(for:asMerged:)`, which skips `takeStandingReadingState`, so a record's older place can't stand over the merged one.
   Then the readers of books whose place changed hear of it (`syncedReadingStates`): one at rest goes to the place's words, or leaves them to the next opening when it can't find them for certain (`takeSyncedReadingState(_:)`).
   A reader whose book's bookmarks or skipped headings changed takes those too, with or without a later place, moving neither its cursor nor playback (`takeSyncedMarks(of:)`); a reader whose text still loads takes nothing before it is here.
6. A synced removal follows the local removal path, including Recently Deleted on iPhone.
   A busy book keeps its place on the Reading List until removal succeeds.
7. `SyncCenter.updateContents` brings each changed book to the other device's version, and its `content` key is applied only once its files are here.
8. Save the library before acknowledging applied keys, and again after step 7 (`syncSaveRows`): a stop before that save leaves a row with its file's old checksum, which the next sync puts right (`SyncCenter.isBehind`, FU109).
   The baseline uses `ownValues` for local differences such as a missing voice so the device won't send them back as edits.

A new book joins by `Library.addBook`, which refuses an `md5Hash` this device has, so a book imported on both stays one on each.
A book's voice that this device lacks isn't applied (`availableVoiceIDs`).
A place's voice, speed, and pitch for one kind of playback travel as one value, so the later change wins whole, a voice missing here included.
An updated device learns the ones it ignored before from the others' next snapshot (100 change files or a day).
While `maySyncNow` is false, sync waits without polling for a storage hold or move to end, or for `libraryWasReadAgain()` when the library returns or recovery ends.

### Places in edited recordings
<!-- id: library-sync-edited-recordings; keys: B213, positions, bookmarks, edited audio, track order, audioPlace; src: TextMouth/Models/AudioEditPlaces.swift, TextMouth/Models/TrackPlaces.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Models/Sync/SyncValueCoding.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/ReaderViewModel+SavedPlaces.swift -->

The reader saves `audioPlace` with a position or bookmark in a single file or a folder of tracks (B213).
It names the book's checksum and the start of the chapter in a single file, or the track's relative name and its last render in a folder.
The merge, the opening reader and the editor follow [the routes a save keeps](audio-edits.md#rendering-the-edited-audio) only as far as the recording here.
When a listener edits a download before opening the reader, the editor includes its new cut along with the earlier ones.
Sync checks the saved chapter lengths and offsets as the reader does before using them to move a place.
Each cancels a cut and its undo before moving the time, so a bookmark inside the restored passage stays at the right word.
A device still waiting for that recording keeps its place until the files arrive.
A change to the transcript or cover can wait while a place in the recording here lands at once.
Matching coordinates and marks need no further read of the package.
An answer giving the time in the new file is stamped just after the entry it answers.
For a change of track order each device keeps its own chapter number in its baseline.
If the listener edits the order before opening a download, a place from another order follows its named track.
The edit drops a mark whose numbers no longer match, even if the new order would make them match again.

TextMouth 0.6.11 through 0.6.14 keep an unknown key of a reading position and leave it out of comparisons.
They would send a bookmark back if it had an extra key, so its mark goes in a separate `bookValue` under the bookmark's ID, with the book's ID in the name and the bookmark's stamp.
An older device can rename a bookmark without changing that mark.
A mark whose numbers have changed no longer applies.
Replace Existing gives a carried time the new recording's mark even when its chapter and time stay the same.
The baseline remembers the file for a received bookmark too, so a change of recording goes out once even at the same time.
A place saved without a mark still travels by chapter and offset alone.

### Places in passages without a recording
<!-- id: library-sync-passage-places; keys: FR113, passage, TranscriptPassageMark, passageKey, companion, narrated book, bookmark; src: TextMouth/Models/Sync/SyncValueCoding.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouthProductionTests/SyncApplyTests.swift, TextMouthProductionTests/SyncMergePropertyTests.swift -->

A place in [a passage that a narrator left out](../reading-a-book.md#passages-without-a-recording) has the key `passage` beside its recording time.
It travels as `audioPlace` does, in a position's own value and in a companion of a bookmark's (`SyncKey.passageKey`), so an older device neither answers it nor loses it.
A rename on an older device leaves the companion in the store if the bookmark's chapter and offset still agree.
An updated app can then take it on its first merge.
When a bookmark moves to a different time, becomes a place in text, or is deleted, `SyncKey.passageChange` clears its known companion.
That clear still applies if the bookmark has returned to its old time by the next merge.
A device whose book lacks the words opens at the time alone and keeps the mark.

### Places of a book that became a recording
<!-- id: library-sync-places-of-other-kind; keys: B250, FU83, booksOfOtherKind, isOfOtherFiles, placesInWords, syncPlacesInRecording, booksAwaitingUpload, text to audio; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/Services/NarratedPlaces.swift -->

A place in a text counts letters and holds the words around it.
A place in a recording counts tenths of a second (P08).
Replace Existing can put a recording in a text's place, or the reverse, and a place read as the other kind is a wrong one.
So the reading position, bookmarks and skipped headings travel with the files they were saved in:
- The device that replaced the book sends its places only once the new content is recorded (`SyncEngine.booksOfOtherKind`).
  Until then, as with a full iCloud Drive, the sync status names the book (`SyncStatus.booksAwaitingUpload`).
  Once another device's version of the same kind wins, they go out at once: kept back unrecorded, they would give way to the store's older ones.
- A device whose book is still the other kind leaves such places unapplied (`isOfOtherFiles`, `booksAwaitingFiles`) until `updateContents` has brought the file; the sync then merges once more.
- A place that a person saves in the text meanwhile goes out at once, since its words lead to it.
  A device that has the recording finds it there (`syncPlacesInRecording`, as Replace Existing does) and records it as an answer to that place (`recordPlaces`), so whatever a person did later still wins.
- What the row lets go of as its files change, such as a voice, is no person's change (`didTurn`).

When `NarratedPlaces` moves a position or bookmark into the recording, it keeps its original numbers and words inside `audioPlace` (B272).
They stay there even if the recording's text lacks the words and the time is approximate.
If another device's text wins, `SyncApplier` answers with that text place, whose words a reader can find again.
Even when letter 101 became time 10.1 seconds, the other device takes the words with the unchanged number.
If the position had no words, the winning text and the original offsets together identify the reply.
Saving at rest keeps the original place, and listening on or going to a new place lets it go.
A place first saved in the recording has no words to look for in a text and keeps its number.
TextMouth 0.6.12 and earlier apply every place at once.

## Reading other devices' files
<!-- id: library-sync-reader-cursor; keys: SyncReader, cursor, seq, snapshot, notArrived, 30 seconds, two minutes; src: TextMouth/Services/Sync/SyncReader.swift, TextMouth/Services/Sync/SyncEngine.swift -->

iCloud Drive promises no order, so `SyncReader` never takes a listing to hold every file.
A device's cursor moves only to the next `seq`: a `seq` that is missing or not readable yet holds it, unless a later snapshot that reads covers it, and then the cursor jumps to that snapshot.
The newest `seq` a device expects is the highest it lists or its `device.json` says.
A device read for the first time starts at its newest readable snapshot.

Reading is bounded (R2): 30 seconds a file and two minutes a moment (`SyncReadLimits`).
A device whose newest files hadn't arrived is named in `notArrived`, which says "Some changes from iPhone haven't downloaded yet"; a later TextMouth's file is left alone and said; a read refused at once for want of a network sets `sawOffline`.

## The save order
<!-- id: library-sync-save-order; keys: crash, SyncStep, registers before cursors, clock, throughSeq, atomic; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncLocalFiles.swift -->

The order is chosen so that a crash between two saves re-reads, never loses:
1. Recording: the outbox file is written first.
   The registers and baseline take the entries in memory at once, before any save that can fail, so a snapshot made after a failed save still holds them.
   Then the clock, the registers, and the baseline are saved.
2. An exchange: publish `device.json`, copy the outbox, read the upload states, retire uploaded files, and read other devices' files.
3. The merge into the registers, then the registers, the clock, and last the cursors.
4. Apply, save the library, then save the baseline.

`SyncStep` names these steps, and `SyncInterruptionTests` stops the engine after each in turn, restarts it on the same files, and checks that nothing is lost, doubled, or different between devices.
