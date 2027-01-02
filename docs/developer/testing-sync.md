# Testing library sync
<!-- id: testing-library-sync; keys: FR43, sync area, run-area.py sync, SyncTestDrive, SyncTwoDevices, SYNC_RUN, TEXTMOUTH_SYNC_FOLDER; src: Scripts/test/areas.conf, TextMouthProductionTests/SyncTestDrive.swift, TextMouthProductionTests/SyncTwoDeviceTests.swift -->

Part of [Testing TextMouth](testing.md).

The design is in [Library sync: the folder, the outbox, and the merge](../architecture/state/library-sync.md), [its second half](../architecture/state/library-sync-store.md), and [what each device holds](../architecture/state/library-sync-devices.md).
What a person hears is in [Syncing your library between your devices](../user/syncing-your-library.md).
No test touches the user's drive or library: every file is made up, in the test's own sandbox.

## The sync area
<!-- id: sync-test-area; keys: [sync], areas.conf, run-area, test classes, hosted tests; src: Scripts/test/areas.conf, Scripts/test/run-area.py, TextMouthProductionTests/SyncFeedTests.swift, TextMouthProductionTests/SyncFeedHostTests.swift, TextMouthProductionTests/LostPackageTests.swift -->

The `[sync]` area of `Scripts/test/areas.conf` holds every class of FR43.
Run it with `python3 Scripts/test/run-area.py sync`, or `make test-area AREAS=sync`; see [Reusable test tools](testing-tools.md).
A new test class goes in the area when its file is made, and `python3 Scripts/test/run-area.py --unassigned` lists one that isn't.

By part, in `TextMouthProductionTests`:
- Stamps, registers, and the merge, which are pure: `SyncStampTests`, `SyncRegistersTests`, `SyncMergePropertyTests` (random orders of merging give one result, and merging twice changes nothing), `SyncProjectionTests`, `SyncApplyTests`, `SyncBaselineTests`, `SyncOrderKeyTests`, `SyncReviewFixTests`.
- The stored formats and the words: `SyncFormatTests`, `OnDiskContractTests` (the names and key sets), `FileDigestTests`, `SyncWordingTests`, `SyncStatusLineTests`.
- The engine and the folder: `SyncEngineTests`, `SyncOutboxTests`, `SyncFolderTests`, `SyncFolderIOTests`, `PlainSyncFolderAccessTests`, `SyncCenterTests`, `SyncSchedulerTests`.
- Books: `StoreBackupTests`, `StoreFetchTests`, `StoreUpdateTests`, `SyncBothFilesKeptTests`, `SyncChangedContentTests`, `SyncPlaceholderTests`, `SyncOpenAndRemoveTests`, `SyncLibraryHostTests`, `SyncReaderPlaceTests`, `SyncOlderVersionsTests`, `LostPackageTests`.
  - `StoreUpdateTests` covers the update plan and `StoreFetch.update`, including a file changed on both devices.
  - `LostPackageTests`, shared with the iPhone's unit bundle, takes whole packages away and looks at each reason to wait or to leave a book alone (B173).
  - `SyncChangedContentTests` runs two devices over one drive: changed descriptions, a transcript, a book file, text-cache changes that upload nothing, a book in use, both devices changing, an upgraded device, and a restored library.
- `SyncFeedTests` covers episode keys, missing rows, recovery, old readers, shared subscriptions and distinct folders.
  `SyncFeedHostTests` checks first downloads and deletions with a real feed store.
  `SyncFeedTwoDeviceTests` runs two engines over one sandbox drive.
- The interface: `SyncSettingsSectionTests` (the Mac), and `PhoneSyncSettingsTests`, `PhoneSyncLifeCycleTests`, and `PhoneReaderCloudPhaseTests` (the phone's decisions, run on the Mac's host).

`SyncSettingsUITests` (`TextMouthiOSUITests`) reads the iPhone's section with sync off: its heading, summary, status, and two buttons, in order, and no Sync Now on the library's summary.
`PhoneSyncFolderAccessTests` (`TextMouthiOSTests`) covers the bookmark, its renewal, and the system's errors on the iPhone; both run on GitHub only.

## Timing the first sync of a large feed library
<!-- id: sync-feed-scale; keys: FR56, SYNC_TIMING, 50000 episodes, outbox, snapshot, SyncFeedTwoDeviceTests; src: TextMouthProductionTests/SyncFeedTests.swift, TextMouth/Services/Sync/SyncEngine.swift -->

`SyncFeedTwoDeviceTests.testFirstSyncOfOneHundredFeedsOfFiveHundredEpisodes` runs without a window or a cloud account.
For the Mac and iPhone times, look for `SYNC_TIMING FR56` in each job's output.
Timing starts after making the 100 feeds and ends when the second engine records which keys landed.
The line gives the bytes of the first change file, the snapshot and a later checkpoint.

The 50,000 receipts, 800 feed fields and 300 folder fields already account for 51,100 keys.
One episode per feed with a place, bookmark and played date adds 300.
The next checkpoint changes one key.

## The stand-in drive and the two devices
<!-- id: sync-test-two-devices; keys: SyncTestDrive, SyncTwoDevices, SyncInterruptionTests, SyncNetworkCaseTests, SyncStep, stop after each step; src: TextMouthProductionTests/SyncTestDrive.swift, TextMouthProductionTests/SyncTwoDeviceTests.swift, TextMouthProductionTests/SyncTestFixtures.swift, TextMouth/Services/Sync/SyncEngine.swift -->

`SyncTestDrive` is a `SyncFolderAccess` over a folder in the test's sandbox, with the cloud's behaviours in the test's hands:
- `setOffline`, so reads of files not downloaded fail at once;
- `setFolderLost`;
- `setUpload`, for every file or one named file: uploaded, uploading, failed, or not reported;
- `setNotDownloaded`, a file in the cloud only;
- `failCopies(after:)`, a copy that stops;
- `readLimits`, `copiedPaths`, and `copiedNames`, to check that every wait was bounded and no file went twice.

`SyncTwoDevices` makes a Mac and a phone, each a real `SyncEngine` with its own files over one drive, and `restart` starts one again from its own files, as after a quit or a crash.
`SyncTestFixtures` makes books, libraries, and entries.

- `SyncTwoDeviceTests` covers out-of-order arrivals and restarts between exchanges.
  `testABookKeepsItsVoiceWhenAnotherDeviceLacksIt` checks that an unavailable voice doesn't clear the choice on the device that has it.
  `testAMergeIsNotSentBackAfterAStopBeforeTheBaselineHasIt` stops between the library and baseline saves.
  Other cases cover a missing baseline, clock skew and folded folders.
- `SyncInterruptionTests`: a copy stopped after its first file is finished by the next exchange, and `testAStopAfterEveryStepLosesNothing` stops the engine after each `SyncStep` (`outboxWrite`, `record`, `copy`, `upload`, `read`, `merge`, `registers`, `clock`, `cursors`, `apply`) and restarts it.
  After each stop every change is in the folder or the outbox, never lost or doubled, and the second device ends with the same state.
- `SyncNetworkCaseTests`: offline reads are refused at once and every wait is at most 30 seconds, and a lost folder keeps the changes for later.

A test that adds a step to the engine adds it to `SyncStep`, so the interruption test covers it.

## Interrupted removals
<!-- id: sync-test-interrupted-removals; keys: B133, B136, B128, testRemovalHistories, SyncHistory, receipts, held removals, Retry; src: TextMouthProductionTests/SyncMergePropertyTests.swift, TextMouthProductionTests/SyncTwoDeviceTests.swift, TextMouthProductionTests/SyncEngineTests.swift, TextMouthProductionTests/SyncCenterTests.swift, TextMouthProductionTests/SyncFeedTests.swift, TextMouthProductionTests/FeedDeleteFeedTests.swift -->

`SyncMergePropertyTests.testRemovalHistories` runs eight schedules over the same two books.
It varies the delivery order, the presence of a third device and a stop just after the outbox write.
`SyncHistory.Device` reopens the engine from disk and exchanges the winning entries a snapshot would carry.

1. The phone starts a backup scan.
2. The Mac removes one book and restarts before recording its [receipt](../architecture/state/library-sync-removals.md#book-removal-receipts).
   A stop at `outboxWrite` forces another restart and replay.
3. The phone restarts, deletes the folder containing both books and moves the survivor to a different folder.
   It records the removed book's replacement content with the earlier scan stamp.
4. The Mac changes the survivor's title.
   The third device, when present, sees one side first.
5. After two exchanges every device must have exactly the survivor's ID, its new title and its chosen folder.

`SyncTwoDeviceTests` also stops the phone after deleting the folder but before recording that change.
The folder returns under the launch hold and the removed book stays gone.
`SyncCenterTests` mixes one successful removal with a failed one, a live row, a missing row and an unreadable one.
Only the successful removal may reach the registers as a deletion.

`SyncEngineTests` checks late first uploads and replacements, an edit still being recorded, a receipt left after recovery and a full disk on the first receipt write.
With 21 removals held and one other book missing, only the missing book comes back.
Recovering all but one leaves that one held across restart.
Separate cases check that a later single removal travels and that confirmation outranks an intervening edit elsewhere.
`SyncCenterTests.testJoiningAgainPutsHeldBooksBack` stops sync and rejoins a store with copies of the held books.

`SyncFeedTests` puts a directory containing a file in place of a feed record.
Its contents must survive and sync must see no deletion until Retry removes the restored record file.
`FeedDeleteFeedTests` makes the records folder read-only and checks the refusal, the pending sync keys and the retry when writing is possible again.

## TEXTMOUTH_SYNC_FOLDER
<!-- id: sync-test-seam-folder; keys: TEXTMOUTH_SYNC_FOLDER, seamFolder, isSeamFolder, DEBUG, sandbox folder, test seam; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift -->

`TEXTMOUTH_SYNC_FOLDER` names a sandbox folder that a Debug build may sync into, as `TEXTMOUTH_EXPORT_TO` does for export.
It exists in Debug builds alone: `SyncCenter.seamFolder()` is compiled under `#if DEBUG` and returns nil otherwise, so a Release build never reads the variable.

With it set:
- the library counts as local, and the folder, or any path inside it, as iCloud Drive (`seamFolder`, `isSeamFolder`), so R6's refusals let a sandbox pass;
- the iPhone's Set Up and Join take the folder as if it had been picked, since a test can't drive the system's picker.

The seam skips the Sync section's judgment of a picked folder, which hid B40.
`PhoneSyncSettingsTests.testTheAppsModelsJudgePickedFoldersAsTheSyncDoes` installs the iPhone's placeholder service and checks both settings models on the forms the Files picker hands from iCloud Drive.
`UbiquitousItemStatusProviderTests` check that each is judged by its path alone.

## The real drive
<!-- id: sync-test-real-drive; keys: SyncRealDriveTests, TEXTMOUTH_CLOUD_TEST_ROOTS, SYNC SPIKE, privacy prompt, TextMouth Cloud Tests, orchestrator; src: TextMouthProductionTests/SyncRealDriveTests.swift, TextMouthProductionTests/CloudDriveTestSupport.swift -->

`SyncRealDriveTests` is the spike of the build plan: what iCloud Drive does with the files sync puts in it.
It is opt-in and skips unless `TEXTMOUTH_CLOUD_TEST_ROOTS` lists a folder named TextMouth Cloud Tests (prefix it `TEST_RUNNER_` for xcodebuild), the rules of [Testing on real cloud drives](#testing-on-real-cloud-drives).
Only the orchestrator runs it, with the user present, because touching iCloud Drive can put a privacy prompt on the screen; no other agent runs it or sets the variable.

Its cases, each in a run folder of its own with files of random bytes, removed when the test ends:
1. the upload state of change files;
2. a clone uses no second copy;
3. a read back after eviction;
4. a listing with evicted files;
5. the identity token without the entitlement;
6. fetching the text one at a time, three at a time as Search Library does, or all at once;
7. a download's progress as the file system shows it.

Each prints its answers as `SYNC SPIKE <case> (<drive>): …` lines and keeps them with the results.
`SyncFetchSampleTests` is the sample's shape, about 100 made-up files shaped like a library's text, and runs everywhere.

## Reading a sync run in the log
<!-- id: sync-test-log-lines; keys: SYNC_RUN, SYNC_BACKUP, SYNC_MERGE, textmouth_debug.log, DiagnosticLog.storage, held removals; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

Sync writes only a few lines, as events in the `storage` category of textmouth_debug.log (see [The diagnostic logs](../user/library-logs.md)), and none holds a title or a path.
- `SYNC_RUN: registers.json holds keys of a later TextMouth, passed by and kept: 12 feedSeen` gives counts by kind, also for `baseline.json`.
- `LIBRARY_INDEX: took the folders' IDs from what the sync last recorded` can end with `, and the reading list, which has 14 books`.
- `SYNC_RUN: <n> book and <m> feed removals were held back…` gives the two counts awaiting Sync Now.
- `SYNC_RUN: the removal of <id> could not be noted…` means both receipt writes failed and sync sends no removal.
- `SYNC_RUN: <n> stamps from other devices were more than a day ahead…`: a device's clock is far ahead, and this one's clock did not follow.
- `SYNC_RUN: <n> files of this device in the sync folder have stayed unreadable for three runs`: a file of this device in the folder can't be read, so isn't known to be the outbox's own.
- `SYNC_BACKUP: …`: a book couldn't be backed up and is passed by for this launch, or the backup stopped; the text names only the error's type.
  A book whose files went as it was copied, or can't be compared yet, has a line of its own, and waits for the next sync.
  So has one with files that hold nothing, which count as away, and one with a file that was cut short and is whole again (B174).
- `SYNC_MERGE: …`: a placeholder couldn't be made for a book (named by the first 8 characters of its ID), a removal didn't happen, or the merge's moves were refused.

A run that works writes nothing: read the status line, and the counts a test reads from `SyncExchangeResult`.
A new log tag in sync code needs `LogContentPolicyTests` on the [test list](testing-github-list.md#an-agents-parts).

## Testing on real cloud drives
<!-- id: testing-real-cloud-drives; keys: File Provider, evict, dataless file, cloud fetch, real drive, sync service; src: TextMouthProductionTests/CloudDriveIntegrationTests.swift, TextMouthProductionTests/CloudDriveTestSupport.swift, TextMouthProductionTests/CloudDriveTestSupportTests.swift, TextMouthProductionTests/LibraryCloudFetchTests.swift, TextMouthProductionTests/LibraryLaunchFilesTests.swift, TextMouth/Services/BookCloudStorageService.swift, research/CLOUD-STORAGE-MANUAL-TESTS-2026-10-03.md -->

CloudDriveIntegrationTests runs the cloud services against real sync services.
It is opt-in: its tests skip unless the TEXTMOUTH_CLOUD_TEST_ROOTS environment variable lists folders for them.

- Make a folder named TextMouth Cloud Tests in each drive to test, and list the folders' full paths, separated by colons. xcodebuild hands a variable to the test host when you set it with the prefix TEST_RUNNER_, as in:
  - `TEST_RUNNER_TEXTMOUTH_CLOUD_TEST_ROOTS="$HOME/Library/CloudStorage/Dropbox/TextMouth Cloud Tests" xcodebuild test -project TextMouth.xcodeproj -scheme TextMouth -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO -only-testing:TextMouthProductionTests/CloudDriveIntegrationTests`
- When any entry isn't the full path of an existing folder with that name inside a cloud drive, or is listed twice, the tests fail and use no folder at all.
  CloudDriveTestSupportTests checks these rules in every ordinary run.
- Each test works only inside a new folder of its own, writes small files of random bytes there (the small-library test uses the repository's TestData books), and deletes the folder when it ends, even after a failure.
  Nothing else on the drive is read or changed, and the app's library stays in the test sandbox.
  With TEST_RUNNER_TEXTMOUTH_CLOUD_TEST_KEEP_SMALL_LIBRARY=1, the small library stays on the drive, for the checks made by hand.
  A run moves about 36 MB up and 10 MB down for each drive.
- `testTheLibraryFetchBringsAnEvictedFileBackWhole` and `testTheLibraryFetchListsAnEvictedFolder` check the library's fetch from the cloud: a 12 MiB file is removed from the Mac, fetched, and read back with downloads refused, so a partial read can't pass, and a folder is removed and listed.
  LibraryCloudFetchTests and LibraryLaunchFilesTests cover the rest with a scripted cloud in every ordinary run.
- Against Dropbox, the tests showed that:
  - Download and removal requests work: a test book's files uploaded within 5 seconds, their downloads were removed at once, and they downloaded again within a second through TextMouth's book service.
  - A file whose download was removed reports its real size, and a clone made before the removal stays readable.
  - A package renamed into the drive, as an import puts a new book in place, syncs as one book, and a hidden folder syncs within 4 seconds.
  - Remove Download refuses a book whose new file hasn't finished uploading.
  - Progress is reported only at 0 and 100 percent for small files, and a file's modification time moves by up to 118 nanoseconds when it downloads again, which is why TextMouth compares the times of a text cache's files to the microsecond.
- TextMouth treats a book's package that iCloud Drive syncs whole as one item.
  Against iCloud Drive and Google Drive, the tests showed that:
  - iCloud Drive syncs a book's package as one item: the package carries the sync flags and the files inside it none, and a request to download or remove one of those files is refused as if the file didn't exist.
    Removing the package's download leaves the whole package in the cloud at once, nothing inside it can be looked up until it downloads again, and TextMouth's book service brought it back within a second.
    Google Drive syncs each file, as Dropbox does, though its package folders carry sync flags too.
  - iCloud Drive uploaded a test book within 10 seconds, and Google Drive within half a minute, since Google Drive waits 15 to 30 seconds before it starts uploading.
  - iCloud Drive publishes the progress of a package as a whole and none for the files inside it, and Google Drive each file's; on a quick download both reported only 0 and 100 percent.
  - Google Drive reports an evicted file's real size.
    iCloud Drive gives a file it downloads again a modification time in whole seconds, so a text book whose package came back has its files read once for their digests when it next opens, before its text cache is trusted.
    Google Drive moves the time by up to 107 nanoseconds, as Dropbox does.
  - On both, a clone made before a removal stays readable, a package renamed into the drive syncs as one book, a hidden folder syncs within half a minute, and Remove Download refuses a book whose new file hasn't finished uploading.
- [research/CLOUD-STORAGE-MANUAL-TESTS-2026-10-03.md](../../research/CLOUD-STORAGE-MANUAL-TESTS-2026-10-03.md) gives the commands for every drive and the matrix of checks to make by hand, with VoiceOver steps.
  That file covers what these tests can't reach: TextMouth's own screens and commands on a real drive, and a drive that is paused, signed out, or offline.
