# Library sync: what each device holds
<!-- id: library-sync-devices; keys: FR43, In Cloud, lost package, Keep on All Devices, Remove Download, sweep; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/StoreRemoval.swift, TextMouth/Services/KeptBooks.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

What puts a synced book's files on a device or takes them off: a package deleted in Finder, Replace Existing over a book that is away, a kept book, and Remove Download.
Then an older library.json put back from a backup, and a merge that can't be saved.
Last, how the iPhone stays awake for the sync that sends its changes.
A book whose files are away is a placeholder ([Library sync: books and rules](library-sync-store.md#placeholders-and-the-pointer)).

## A feed item on two devices
<!-- id: sync-episode-devices; keys: FR56, SyncEpisode, waitingEpisodes, feedBookmark, playedDate, deletedDate, SyncedReadingState, unplayedForSync; src: TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/ReaderViewModel+SavedPlaces.swift -->

An episode or article has a local book ID on each device.
`SyncEpisode` names it by the first 32 hex digits of SHA-256 of the retained `FeedItem.id` in NFC, matching Swift string equality.
`SyncProjection` reads the [episode keys](library-sync.md#keys-registers-and-merging) from the download or kept row and the played and deletion dates from the feed record.
A missing row cannot remove bookmarks, and an item missing from the listing cannot report Mark Unplayed.
After Mark Unplayed, a short list keeps the item in the record until `syncDidRecordFeeds` sees the cleared date or sync stops.
An earlier recording still carrying the played date cannot release it.
`SyncLaunchHold` protects missing marks in a rebuilt index until the host accepts them, even if the first save fails.
It also protects the bookmarks of an episode whose row is gone, as after Move to Library, or made anew, and the record asks for a merge (`changesWaitingEpisodes`).
A deletion older than this start of TextMouth that the first record with the feeds finds goes into the baseline alone: it was made for this device.
What the host refuses waits alone (`SyncFeedRefusals`): the deletion of an open episode, or a feed's setting that a person changed during the merge.

Of [two subscriptions to one feed](library-sync.md#merging-feeds-the-reading-list-and-folders), a copy on which nothing was chosen takes the choice made for the other.
The feed stays subscribed while one copy is (`SyncFeedAliases.isOfOneCopy`).
Delete Feed… on a device that has yet to hear of the other copy leaves that one alone.
When an old record finally goes after a fresh subscription, `SyncFeedAliases.sending` passes the old episode entries to the first surviving copy with their original stamps.
`FeedStore.deletedForSync` lets a saved deletion reach sync even when a failed write had held its presence back.

`SyncMerge` uses the book's checkpoint stamps and bookmark numbering.
No episode file or placeholder crosses the sync folder.
For an item without a row, `SyncFeedApplication.waiting` gives the feed store the winning place and bookmarks for the [first download](library-index-reading-feeds.md#removing-and-restoring-a-feed-items-file).
The registers keep these values across launches.
An updated device reads the episode entries it ignored before at its first sync (`SyncReader.readAgain`).
An item or a row that takes one of them sends nothing: a change of an episode that equals its winner goes into the baseline alone.
What waited can be older than what was recorded since, so a new row sends only a place later than the one known (`olderWaitingKeys`).
An open reader receives the same `SyncedReadingState` as for a book, with the writer of the episode's position.
It takes bookmarks while playing and moves to a later place only at rest.
If the listener moves during the merge, `SyncRowMerge` leaves that change for the next recording, and it alone waits (`staleEpisodeKeys`).

### Episode details in the debug log
<!-- id: sync-episode-log; keys: FR56, logTag, diagnosticTitle, playback, save failure, private feed; src: TextMouth/Models/FeedBookLink.swift, TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Services/AudioPlaybackService.swift, TextMouth/Services/PersistenceFailureCenter.swift, TextMouth/Services/BookCloudStorageService.swift -->

A feed item's ID may be a private address, and its title can appear in both the package and the audio file name.
Use `FeedBookLink.logTag` for an item and `FeedItemPackage.logTag` for a package.
Keep a provider's explanation for the listener.
The log can name an error by domain and code without repeating a title or address from the explanation.

## A book whose whole package is gone
<!-- id: sync-lost-packages; keys: B173, LostPackages, returnLostPackages, putBackLostPackages, neverRead, restored iPhone, deleted in Finder, LostPackageTests; src: TextMouth/ViewModels/LibraryViewModel+LostPackages.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouthProductionTests/LostPackageTests.swift -->

Without a package a book has no pointer, so it could be neither opened nor downloaded: after its deletion in Finder, or on an iPhone restored from a backup, which holds no downloads.
A folder left empty, or with nothing but the book's record and Finder's own hidden file, counts as gone too (`LostPackages.isLost`).
`SyncCenter.returnLostPackages()` gives the book its placeholder again:
- in every sync that reads the sync folder, before the merge, even when the folder can't be read;
- when the Mac's TextMouth becomes active, once it has shown a Library window (`LibraryCloudRefresher`); and
- before Stop Syncing counts the books that only the sync folder has, unless a sync is running, which looks itself.

- `LostPackages.stage` finds them off the main actor and makes each placeholder aside.
  It leaves out a book the sync folder doesn't hold, as one that another device removed, a feed's item, a book its web address brings, and one whose package is elsewhere in the library or on its way to Recently Deleted.
  While a folder of the library can't be read it makes none, since what is missing may be there.
- `putBackLostPackages` puts them in their places on the main actor, 500 at a time (`LostPackages.atOnce`), each time with one change of the list and one save, on disk at once.
  Between two of these other work gets a turn.
  It looks again first: a book being moved, read again or written waits for the next look, and so do all while an import runs.
  Nothing is replaced but such a folder.
- The row keeps its place, bookmarks and choices, and forgets what a reading recorded (`neverRead(at:holding:)`), so the first reading takes the text edited on any device.
- On the Mac such a book gets Remove Download's mark, unless it is kept.
- A reader that couldn't open the book loads it then (`packagesCameBack`), and an open audiobook downloads as it plays on (`chapterHasFileOnlyInCloud`).
- A folder can be renamed or moved while a book in it has no package: only the book's row goes along (`LibraryTransitionDiskWork.perform`).
  One whose disk is away still stops the edit.
- On a restored iPhone the row of a book that another device has removed since gets no placeholder.
  Its removal names its file anew first (`takePackage`), since such a row names the app's old folder.

## An older library.json
<!-- id: library-sync-older-index; keys: B120, indexNumber, backup, Time Machine, LibraryLoadResult.older, IndexMemory; src: TextMouth/Models/Library.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift -->

A library.json put back from a backup differs from the baseline, so the next recording would send its values as the listener's newest.
`SyncEngine.saveBaseline` therefore notes the `indexNumber` that this process last read, wrote or tried to write.
A write that failed counts too, since what is recorded after it is newer than the file.
So does a save that a feed's own index ended before library.json was tried (`countUntriedLibraryFile`).

`LibraryPersistenceService.load` takes an index with a smaller number, or with none, for older (`.older`) and makes the library again:
- the rows from the packages' records, as for an index that is gone; a package whose record can't be read keeps the copy's row;
- the folders, with their listening options, and the Reading List from the baseline (`SyncProjection.restoringArrangement(ofOlder:)`);
- from the copy only what neither holds: sort settings, feed items on the list, and [rows this TextMouth can't read](library-index.md#rows-this-textmouth-cannot-read).

An index taken for older by mistake costs that rebuild, and what was changed in the folders and the Reading List since the last recording, normally in the last two seconds.
No book, place or bookmark is lost.
`load` doesn't save it: a save before launch's repair would clear the [checkpoint journal](library-index.md#who-may-write-the-library), so `loadLibraryIndex` saves after it.
Neither a baseline without a number, from before 0.6.19, nor sync that is off, nor a library in a cloud folder makes an index older.

## A merge that can't be saved
<!-- id: library-sync-unsaved; keys: B379, didApply, noteUnsaved, absorbUnsaved, noteSaved, unsavedFeedIDs, full disk, failed save; src: TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

When the library or a feed's record can't be saved after a merge, as on a full disk, the merged rows stay in memory and their keys wait for the next sync.
From then on the baseline in memory goes with the library in memory, and `baseline.json` with what the next start finds (`SyncProjection.saved`).
That start makes the library again from the packages' records, since its library.json is behind.
So `baseline.json` keeps an old value only where a file that couldn't be written has it: `syncUnsavedRecords` names those files, and `SyncUnsavedRecords.holds(_:)` says it for each key.
`SyncEngine.didApply` notes what the merge brought, and the next recording takes into the baseline what the library has of it (`absorbUnsaved(in:removed:unsaved:)`).
So none of it goes out as a change made here, whatever the other devices say by then, but a change the listener makes of it does.
A sync that goes on to download changed books makes that recording first, since the downloads can take minutes.
Only a change back to what the file has, made in the seconds before that recording, is not seen: the next sync brings the merged value again.
Once a merge lands, all of the library is saved, and the two baselines are one again (`noteSaved(besides:)`), but for a feed whose record still waits.

## A book replaced before its download
<!-- id: library-sync-replaced-away; keys: B255, unheld, replacementVersion, learningFiles, listingFilesThatWaited, sync off; src: TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/Sync/SyncFormats.swift -->

With sync off nothing can be fetched, so Replace Existing can meet a book whose files are in the cloud alone.
The pointer it hands on then has the format `StorePointer.replacementVersion`, and in `unheld` the files it leaves there, such as a transcript.
The next copy goes up as that book's next version and lists them, so no device loses them.
Of a book never downloaded nobody here knows the files: `learningFiles(of:in:)` reads them from the manifest the pointer names.
TextMouth 0.6.12 and earlier read such a pointer as none, and keep the new copy on that device.

## Keep on All Devices and the downloads after a sync
<!-- id: library-sync-keep-downloads; keys: SyncBookField.keep, KeptBooks, keptBookIDs, setKeep, downloadEvictedKeptBooks, allowsDownloads, usesAnyConnection, Low Data Mode; src: TextMouth/Services/KeptBooks.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/Feeds/NetworkReachability.swift -->

Keep on All Devices is a register, `SyncBookField.keep`, `true` or `false`, stamped by `SyncCenter.setKeep(_:for:)` when a person chooses.
`SyncProjection.of` never projects it and `SyncMerge.apply` applies it to no row, so it lives only in the registers and the folder, and adds no key to library.json, config.json, or bookInfo.json (R5).
`SyncCenter.keptBookIDs` hands the set to `KeptBooks.setSyncedBooks`, and `KeptBooks.isKept` answers for the person's own keeps, the reading list's, and these.

After each run `LibraryViewModel.syncDidApply(keptBookIDs:mayDownload:)` calls `downloadEvictedKeptBooks(in:afterSync: true)`:
- it downloads kept and listed books that are only in the cloud here, one at a time, as many as fit in the free space less 1 GB (`downloadWhatFits`, sized from the manifests by `StoreBookStorage.bytesToDownload`);
- `mayDownload` is `SyncCenter.mayDownload(asked:)`, `NetworkPathReport.allowsDownloads`, under [The moments](library-sync-store.md#the-moments).
  By default it needs a satisfied path that is neither expensive nor constrained, so it starts on Wi-Fi or Ethernet with Low Data Mode off and waits otherwise;
  nothing starts before the first path report, except after Sync Now;
- a library in a cloud folder is left to the cloud refresher, and a synced library to this call alone;
- the reading list's keeping is a choice of each device (`keepsReadingListBooks`), worked out and never written (`observeReadingListKeeping`).

## Freeing a synced book
<!-- id: library-sync-freeing; keys: StoreRemoval, SyncRemovalRefusal, FreeingCheck, removeDownloadAsync, BooksOnThisDevice, SyncDeviceSettings, BooksFreedOnPurpose, sweep; src: TextMouth/Services/Sync/StoreRemoval.swift, TextMouth/Services/Sync/StoreBookStorage.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Models/Sync/SyncDeviceSettings.swift, TextMouth/Services/Sync/SyncSpaceSettings.swift, TextMouth/Views/Settings/SyncSpaceControls.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift -->

`StoreRemoval.removeDownload(of:bookID:mayDownload:)` frees a book's own files (`StoreBackup.role` content) and leaves the record, the text, and every other file.
Never the last copy.
In order, each step before the next:
- the pointer names this store and a manifest; the manifest read from the folder is what its name says;
- every blob and the manifest are listed and `uploadState` is `.uploaded` (not `.uploading`, not `.notReported`), then each file here that would go is the manifest's by size and SHA-256;
- each blob is read back into staging and matches the manifest;
- the files are listed again and compared by size, time, and file number, and `FreeingCheck.current` is asked (the library's protections, row, setting, sync on, `maySyncNow`, on the main actor);
- the pointer is written with the files away, then the entries are removed, then the folder's copies of the blobs are evicted.
A refusal is a `SyncRemovalRefusal`, with the package unchanged; `SyncWording.removalRefusal` says it.
`mayDownload` is false on a costly path, checked before anything is hashed.

`SyncCenter.removeBookDownload` refuses while the backup has the book queued or awaiting its upload record, and unless the registers hold its content (`backupForbidsFreeing`).
`StoreBackup.back(up:)` refuses a package that lacks a file, unless TextMouth itself deleted it, and `markUploaded` takes each file's `onThisDevice` from the files found.
`StoreRemoval` refuses, as for a book changed here, while a track that TextMouth deleted has not gone up as a deletion, since nothing could tell the two apart afterwards.
One that only went missing holds nothing back (B203).
Another file that TextMouth deleted, such as a transcript, stays deleted through Remove Download and Download Now, and the next backup uploads that (B38).
One that is away stays listed so, though a person has written another in its place, and the next download keeps both (B369).
`BookCloudStorage.removeDownloadAsync` is the seam; `StoreBookStorage` answers it, refusing a book being fetched, and with sync off in a local library.

The settings are `SyncPreferences.booksOnThisDevice`, `removeAfterDays`, and `removalsBeganAt`, with `freedOnPurpose`: machine-local keys, never in config.json.
`DownloadDaysDraft` holds a shorter interval for either kind of download until the view leaves, the window closes, the Mac app quits or the iPhone app enters the background.
It drops the draft if the stored choice changes or a feed returns to the global setting, and saves longer intervals and Off at once.
`SyncSpacePolicy` counts days in 24-hour units from the latest of the opening, the play, the pointer's last write, and `removalsBeganAt`.
`LibraryCloudCommands.removeUnopenedDownloads` is the sweep after each sync: one at a time, at most 25 removals, one summary.
`downloadMissingBooks` is All books: it checks `pathIsCostly` and the choice before each book, and skips what `BooksFreedOnPurpose` holds, the books that lost files in Finder among them (B149, B203).

## The iPhone's background hold
<!-- id: library-sync-iphone-hold; keys: beginHold, HoldEnd, didEnterBackground, background task, 20 seconds, PhoneLifeCycle; src: TextMouth/Phone/PhoneSyncLifeCycle.swift, TextMouth/Platform/iOS/App/TextMouthAppDelegate.swift -->

`PhoneSyncLifeCycle.install` joins the moments to the phone's life cycle.
- On `didBecomeActive` it fires `.active`, except for the first activation of an app launched to the screen, whose launch sync has begun already; an app launched with no screen counts its first.
- On `didEnterBackground` it begins a background hold named sync, fires `.background`, and ends the hold at whichever comes first: the send being done (`SyncCenter.waitForSend`), also while a book still downloads, or `backgroundHold`, 20 seconds.
  `HoldEnd` makes the end run once however many times it is asked, since the wait can't be cancelled.
- With sync off every handler does nothing (R1).

## A file changed on two devices at once
<!-- id: library-sync-both-files-kept; keys: B161, madeFrom, madeHere, StoreManifest.fork, withoutRivals, keptBothFiles, conflict, Kept Copies; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Models/Sync/SyncWording.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift -->

A content register says which version is newest, not what it was made from, so the versions say it themselves (B161).
A manifest's `madeFrom` names the versions before it, the newest first, at most 100, and `beginning` after the book's first.
The pointer keeps the list of the version it names, and `madeHere` where this device made that version.

`StoreManifest.fork(named:from:)` finds that the incoming version and the one held here were made at the same time:
- the incoming one doesn't name the held one, and
- its list reaches back past it: both name an earlier version, or the list goes to `beginning`.

`StoreUpdatePlan.make` then keeps each of the book's own files that would go, as a kept download, unless the version both were made from had it: that one was replaced knowingly.
Where that version is damaged or not in the folder, each file that goes is kept, on every device that holds it.
Of a file that Remove Download freed, only the device that made the version (`madeHere`) fetches a copy, since no device may have the file any more.

A change not uploaded yet needs no list, since the pointer already tells it from the version held.
The file here stays the book, the incoming one becomes the kept download, and the next backup sends the file here to every device.
Under two names the package would hold two books, so `withoutRivals` leaves the incoming file out and the row keeps its own.

Uploaded or not, what only this device's version changed stays, too (FU20).
`StorePointer.countingAsUnsent(since:wonBy:hasSections:)` compares three lists: the version both were made from, the one here, and the later one.
A file the later version left as it was, and this one changed, added or deleted, counts as a change yet to go up, so the next version has both devices' work.
The package's pointer says so only once the update has ended: if it is put off or stopped, the next to come can be a version made with this one seen.
A file both changed goes to the later version, and the other is kept as above, unless [one of the two went on from the other](#an-earlier-file-of-the-book-that-comes-back).
A file that is away says nothing of the others, unless it is a new one of the book's own that the later version didn't drop: then that version wins whole.
Without the version both were made from, the later one wins unless the device can still identify [an earlier draft](#a-draft-that-returns-with-another-devices-book).
Where both versions still share a track of an audiobook, each side's new tracks join as before.
A talking book's manifest.json has each section's times in the tracks, so where both changed a file of one, `StoreUpdatePlan.keepsRecording(here:there:isUnsent:)` gives it whole to one device (DR30).
That is the one that changed the sound, before one that only changed names; its manifest moves in first, so that no stop leaves old times beside new sound.

`StoreUpdateOutcome.keptBothFiles` has `syncDidUpdateContent` announce once where the other file is (`SyncWording.keptBothFiles`), with `StoreUpdateOutcome.usesOwnFile` saying which words are said.
What [a pointer of an older TextMouth leaves unclear](library-sync-store.md#a-book-whose-own-file-has-such-a-name) is kept without that announcement, since there may have been only one change.
After a [stop](library-sync-store.md#a-stop-between-two-steps) before the last pointer write, the update that goes on from there announces it.
The copy is a whole file on that device, so nothing in the sync folder has to stay for it, and deleting it frees its space.

Where two lists end at their 100 names without a common one, `reachingBack` follows each through the manifest it ends with.
Without that, a device that was away for longer took what came for an ordinary version, and its own went without a copy (B369).

TextMouth 0.6.10 and earlier pass over both keys, and leave them out of what they write.
So a version from them is taken as an ordinary one, and a file it displaces is kept only where the change here wasn't uploaded yet.

### Descriptions and a transcript written on two devices
<!-- id: library-sync-words-apart; keys: B369, countCorrectionsAsUnsent, WordsGivingWay, isByHand, wordsPassedOver, mendPointer, picture descriptions, transcript; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift -->

The picture descriptions and the transcript are kept too, where neither device's words went on from the other's (`countCorrectionsAsUnsent`, B369).
The file's own history tells, or the book's where it has none.
Words here that haven't gone up stay in use, and the other device's are the kept download.
`madeWithout` is about the book's own file alone, so the first device then takes these words as an ordinary change.
Words that only TextMouth wrote are neither kept nor told of, since Describe Pictures or Transcribe Audio can have run on both devices (`StoreUpdatePlan.isByHand`).
Kept Copies calls each by what it holds (`KeptCopyWording.name`), never by the name of its file.

TextMouth 0.6.17 and earlier put descriptions or a transcript of their own that haven't gone up over another device's, and keep no copy.
The device that made the version right before theirs then keeps its words, without a sentence, since they may as well have been corrected there on purpose (`wordsPassedOver`).
A version without the key `carriedFrom` is such a TextMouth's: every other has it, empty where there is nothing to say.

Nothing tells which words those here went on from once a power cut damaged the pointer, or where it lists the file as away.
What a person wrote in the version's is then kept too, again without a sentence, unless its copy is damaged (`mendPointer`, `StoreFetch.fetch`).

### A draft that returns with another device's book
<!-- id: library-sync-carried-text; keys: B366, carriedFrom, CarriedFile, countCorrectionsAsUnsent, picture descriptions, transcript; src: TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreRemoval.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift, TextMouthProductionTests/OnDiskContractTests.swift -->

A third device's book can bring back a draft of picture descriptions or a transcript (B366).
If the file matches one this device has since corrected, by path and digest, the correction counts as unsent too.
Only the versions since the two parted count, since a writer can have put an earlier wording back on purpose.
Where a missing or damaged version leaves this in doubt, the device keeps a copy before replacing or removing the file.

Both writers can take the third device's book before either hears of the other's new version.
The pointer and manifest then keep the earlier versions of each file carried over in `carriedFrom`, by path.
Each entry gives the file's `sha256` and the names of at most 100 earlier manifests in `versions`, newest first.
A full list takes about 8 KB, as `madeFrom` does.
Where words waited here for another device's book, the first name is the version that had them.
Another correction goes on from those versions too.
Whether the other device had seen the newest words here is asked before whether its own are an earlier draft, since someone can have put a draft back on purpose.
If this device had written its words before the other version came, only its own earlier versions count for those words.
When the other wording comes back with a third device's book, the two changes are independent, so the later file is used and the other stays in Kept Copies.
The book's own `madeFrom` and `madeWithout` stay as they were.
TextMouth 0.6.17 and earlier pass over the optional key and drop it when writing.
If the words themselves have not changed, a device that already knows their earlier versions keeps that list.
The correcting device can still recognize a draft in its own `madeFrom`.

Undo Cleanup puts back the words of before the fork, which FU20 alone would take for words left as they were.
A device that has the replaced words sees in the history that they were replaced, and doesn't send them again.
The device that put the others back notes the replaced ones in its pointer's `carriedFrom`.
Its next version says so, even if no file differs (`StoreBackup.back`).

### An earlier file of the book that comes back
<!-- id: library-sync-earlier-book; keys: B370, earlierBook, bookLine, hasWaiting, carriedFrom, older edition, put back, three devices; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift -->

A device can hold an earlier file of the book when a third device's version comes, made before that file.
It goes on with its file (FU20) and sends the two together, as the book's latest version.
The device that had replaced that file since took it back, as though both had changed the book (B370).

So a file that stays as another device's version comes keeps its own line of versions, in `carriedFrom`, as words do.
`StoreManifest.bookLine` gives that line, or else the version's own without those that `madeWithout` names.
Of the two files, one can have gone on from the other, and then both devices began with that other one:
- This device's did where its line names a version of the other's, and each version since, that one included, has the very file that comes (`StoreFetch.earlierBook`).
- The other's did where its line names the version held here: somebody changed this file there, or put an earlier one back.

In the first case this device's file stays, as one not sent yet does, and the next version brings it to every device.
The file passed over becomes a kept copy without an announcement, so that a mistake here would lose nothing.
In the second the later version wins, and this device's file is kept and told of, as above.
Where somebody put back the very file that the version held here has, the next version says so with the same files (`StoreBackup.back`).

In any doubt the later version wins, as above: where one of those versions can't be read or has another file, where this device's file is away, and for a book of several files.
So it does where one of them was made without the version before it (`madeWithout`).
Mostly a changed file alone stays in the place of another device's, so somebody can have gone back to this one on purpose, even if no version tells of the change.
For that, the line names each version with the file, also where nobody had changed it (`StorePointer.textChanged`).
TextMouth 0.6.17 and earlier drop the line, so what they bring back wins too.

In a pointer, a line is of the file that the version named has, or of the one here that waits to go up (`StorePointer.hasWaiting`).
So it goes when an update or a download brings another file in, and where nothing tells what the book's file here was made from (`setAllVersionsAside`).

### Versions made without another device's file
<!-- id: library-sync-made-without; keys: FU104, madeWithout, filesBeforeSetAside, leavingOutFilesSetAside, newestSeen, usesOwnFile, KeptCopyNote; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/KeptCopyNote.swift, TextMouth/Models/Sync/SyncInterfaces.swift, TextMouthProductionTests/SyncBothFilesKeptTests.swift -->

A version made while a file of this device stayed in another's place names the versions it was made without (`madeWithout`, a part of `madeFrom`, on both pointer and manifest).
`filesBeforeSetAside` answers for a device that holds one of those as `beforeFork` does for a fork, so the plan keeps its file and tells it.
`madeWithout` is handed on by every later version until `madeFrom` no longer reaches it; TextMouth 0.6.12 and earlier drop the key.
The list is kept up while the file made here has yet to go up, over every version taken meanwhile, including one that won against the version that set the file aside, and the word is said with the first of them alone.
A backup that finds the version's own file here again trims `madeWithout` back to `madeFrom`.
A download leaves out what was set aside, with the text and index read from it, while the file made here is in the package (`leavingOutFilesSetAside`).
Where both devices went on from the version that was set aside, what both had seen is the newest version before the list, for a fork as for a next version (`StoreManifest.newestSeen(from:)`).
`keep` notes the old path and the version in the extended attribute `com.textmouth.keptCopy` (`KeptCopyNote`), and files of one version appear as one row.
