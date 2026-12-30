# Temporary books and Terminal in TextMouth

On Mac or iPhone, choose Open Temporary Book from Add to hear a file, some text or a web page once.
On the Mac you can also use File, or type `pbpaste | tmouth open -` in Terminal.
On iPhone you can choose Open Temporarily when another app sends a file.
You hear “Temporary book” before the title.
Read, search, jump by heading or page, edit and leave bookmarks as usual.
The book stays off the Library’s lists and off your other devices.
Choose Save to Library to keep it and carry on at the same word in the same reader.
Closing the reader deletes only TextMouth’s copy.
By default, if you changed anything, you can save it, delete it or cancel the close.
If the app stops unexpectedly, it brings back changed copies and clears the rest.

## Recommendation

Give each temporary book its own one-book `LibraryViewModel` on this device, outside the folder the user can move or share.
Open a fresh copy even for an exact match, since editing a permanent twin would defeat the choice.
Use the Mac app as the only writer for Terminal.
These are my choices for 0.6.21 based on code reading, including both issues’ first decisions at `4608bfd9a4`.
I count each numbered place below once if I expect an app change there, excluding tests, translations and Terminal from these estimates.

- **Design A** marks a normal library row and changes about 61 of 62 places, roughly 5,300–7,500 Swift lines.
  The reader stays bound to the same model at 30, but every consumer must distinguish the row and even a checkpoint can leave evidence.
  Miss 15 and the book syncs, or miss 17 and its removal can travel.
  A crash leaves the row and package for an older app to expose, adopt or sync before cleanup.
- **Design B** puts a small library beside the normal one in the data folder and changes about 48 places, roughly 4,700–6,700 lines.
  The older app should ignore a sibling folder outside `Library`, but a crash leaves files another Mac can copy or mistake for abandoned work.
  This needs special handling for backup and moves at 16 and 19 and cannot stop an outside provider copying the folder.
  Miss 6 and saving one private row could replace the listener’s entire index.
- **Design C** puts the small library in local Application Support and changes about 46 places, roughly 4,300–6,050 lines.
  I would test 1, 2, 4, 5, 7, 8, 12, 15–21, 25 and 26 without changing those paths.
  A crash leaves a local session the older app should ignore.
  A missed path override at 3 can still put files in reach of repair, and 6 needs a guard here too.
  I would choose B if every supported data folder guaranteed a private, unshared area outside moves and backups.

## Where the code expects a book to stay

I read both targets at `eb4cc36b24` for FR131 and FR132.
Each entry names the Swift file without `.swift` and the symbol, sometimes at both ends of a call.
Instructions and estimates are my proposals, and the predictions about older builds are inferences from this tree.

### The record

1. `Library.encode(to:)` writes non-feed `libraryBooks` and unreadable rows to `library.json`, so give neither group a private row.
   `Book` preserves unknown keys, so I expect this build to carry a future flag yet treat a marked book as permanent.
2. `LibraryPersistenceService.writeLibraryFileIfChanged` compares bytes without `Library.IndexNumber`, then numbers the changed file.
   `SyncEngine.saveBaseline` notes the number and `LibraryPersistenceService.load` can rebuild an older index from packages and sync.
   Leave the number, baseline and `reading-checkpoints.json` untouched.
3. `Book.tmbDirectory` tries `ImportStaging.directory`, then `FileLocation.packageDirectory` chooses the feed or `TextMouthPaths.libraryFolderName` under the data root.
   Carry a private root through `Book` and `FileLocation` copies and set `filePath` too, since `bookFileURL` trusts it.
4. `Book.saveBookInfoThrowing` uses `StoredBookRecord.toReplace` and `BookInfo.saveRecord` for metadata, state, bookmarks and a separate content index.
   Reuse the revision logic locally and keep the session marker outside `bookInfo.json`.
5. `LibraryViewModel+Migration.repairLibrary` reconciles places, paths, retired books and shared packages at launch.
   It, `FileImportService.rebuildDirectoryStructure` and `LibraryPersistenceService.rebuilt` reach `adoptOrphanedTMBPackages`, which walks `Library` for visible `.tmb` folders.
   Keep even half-made private copies outside `TextMouthPaths.libraryDir`.
6. `LibraryViewModel.init(initializeServices: false)` skips startup, yet setting `library` signals `SyncCenter.shared` and `save` queues the model for the real index.
   Give it an explicit destination and make the shared writer reject a private snapshot before touching its queue, even an empty snapshot.

### What the listener can find

7. `LibraryViewModel+FolderManagement.displayedBooks` sorts and searches rows from `books(listedAt:context:sortedBy:articles:)`.
   Keep the copy out of both `library.books` for filters and `libraryBooks` for `LibraryListCache.bookCount`, before sorting or limiting Unopened, Recently Opened or custom views.
8. `LibrarySearchSelection.books` in `LibrarySearchScope` filters all rows and `LibraryViewModel.startupMaintenanceDidEnd` starts `LibrarySearchPreparation` in `LibrarySearchPreparer`.
   Keep temporary text out of `LibrarySearchTextStore` in `LibrarySearchText`, which writes by book ID, and search within the reader.
9. `LibraryViewModel+BookOperations.registerOpenBook` saves `lastOpenedBookID` for Continue Listening and `PhoneSession.bookInReach` can pick the most recent row.
   Preserve the listener’s old choice until Save, even on an open without Play.
10. Suppress `LibraryViewModel+ReadingList.addImportedBooksToReadingList`, which follows the import request, and `addToReadingList` for private IDs, even when Add came from the list.
11. `LibraryViewModel+Duplicates.duplicateMatch` checks hashes, paths and addresses while `DuplicateFinderModel.runScan` uses `booksForDuplicateScan`.
    Compare only at Save and offer Keep Both or Cancel, never automatic replacement.
12. `RecentlyDeletedBooks.removeWithFiles` involves sync and `takePackage` can delete unshared files.
    Discard only the verified private directory, bypassing retirement, Trash and Recently Deleted.
13. `ReaderViewModel+Playback` calls `ReadingStatsService.startSession` and `markBookFinished`, which can end another session, record a title and post `bookDidFinish`.
    Skip the shared statistics service until Save, then count only subsequent listening.
14. `TimeRemainingTally.sum` uses listed IDs and live positions, so keep the private ID out of totals.
    `ReaderViewModel+SpeakInfo.infoSubject` and `PhoneSpeakInfo.subject` build `LibraryInfoSubject` through `LibraryInfoRow`.
    In `LibraryInfoWording`’s `BookInfoFacts` keep reader progress and time, say “Temporary” and omit folder and cloud claims.

### What travels

15. `SyncProjection.of` includes positions and bookmarks for every non-feed row and handles episodes separately.
    `LibraryViewModel+Sync.applySync` can create packages, so keep only the permanent host and exclude temporary IDs and place changes.
16. `SyncCenter.scanBooksForBackup` separately picks from `libraryBooks` and `StoreBackup.back` reads packages.
    Keep both records and files out and request system backup exclusion before writing.
17. `SyncLocalFiles.removing` writes receipts that `SyncEngine.record` checks before sending deletions.
    Never go through removal on close, even for a known package ID.
18. `SyncApplier.addNewBooks` can skip an existing file hash and chooses the oldest matching arrival.
    Give copies fresh IDs on both devices and explain before Keep Both that the second copy and its places may stay local.
19. `DataDirectoryMigrator.copyItems` follows `DataDirectoryCopyPlan`, which includes hidden folders.
    Keep sessions off the movable drive and respect `LibraryViewModel+Migration.withStorageWorkHeld` during moves and rebuilds.
20. `Library.feedIndexRows` gathers live and shelved links and `LibraryViewModel+MoveToLibrary.moveToLibraryReturningOutcome` changes the feed first.
    Borrow `StorageBoundary.shared.holdWork` in `StorageGeneration` and the package move notifications only, leaving feed ownership, downloads and playback alone.

### Work that outlives a command

21. `LibraryViewModel+Migration.updateContentCachesAndStatistics` settles interrupted work, refreshes metadata and rebuilds text and counts.
    `booksNeedingCacheUpdate` checks the cache version and `PageReaderVersions.isDueForPages`.
    Keep IDs out of these passes and `LibraryViewModel+FollowedReadings.readBooksAgain`’s saved progress, recovering changed copies before any upgrade.
22. `LibraryViewModel+Pictures.describeAndSavePictures` can save partial results and `LibraryViewModel+ScanReadings.readScanAgain` can replace text after a question.
    Offer both on request, tracking changes through the final write.
23. `LibraryViewModel+Duplicates.finishAddedBook` offers transcription and `TranscriptionJobCenter.start` looks up the row again before installing the result.
    Hold the session through installation and cancel just this book’s work on Delete.
24. `LibraryViewModel+Cloud` refreshes `cloudPackages` and `downloadMissingBooks` walks the rows.
    Give `ReaderViewModel+CloudDownload.continueOpening` its own local state so it cannot reset the library location or queue downloads, eviction or Keep requests.
25. `WebReloadSchedule.dueBooks` uses library rows, so keep the private address only for manual reload until Save.
26. `KeptCopiesModel.reload` lists package copies and `carryOut` rechecks the row, so supply both from the session through Save or Delete.
27. `AppDelegate.applicationShouldTerminate` consults `QuitReason.currentRequestEndsTheSession` and guards moves, recording, audio edits and unsaved changes.
    `heldWork` covers feed downloads and writes, re-reads, speech exports and sync, while `applicationWillTerminate` cancels transcription and flushes saves.
    I found no `LibraryWorkPower` at this commit.
    Review temporary books and wait for their work on ordinary Quit, relying on recovery at logout, forced exit or a memory emergency.

### The reader

28. `TextMouthApp` opens a `WindowGroup` by UUID and `BookReaderWindowView.init` looks up the row or supplies “Unknown”.
    Resolve the ID to the right model for both window and sheets, reopening changed copies explicitly since `AppDelegate.disableWindowRestoration` turns restoration off.
29. `BookReaderWindowView` calls `ReaderViewModel.close` on disappearance and `BookWindows.close` can close readers directly.
    Intercept Command-W, Close All, window close and in-place replacement before either, deciding once when the final owner leaves.
30. `ReaderViewModel.libraryViewModel` is fixed at creation and `observeLibraryUpdates`, `observeSyncedReadingStates` and `observeReadingList` subscribe to it.
    Rebind these, playback settings, sheets and open counts in the same reader on Save, preserving UUID, selection, place and playback.
31. `ReaderViewModel+FolderNavigation.goThroughFolder` and `ReaderViewModel+Playback.successionInFolder` ask `LibraryViewModel+Succession.succession` for a neighbour.
    Disable both directions and automatic advance, preserving repeat and `ReaderViewModel+Bookmarks.goBack` to the reader’s own saved place or link.
32. `ReaderViewModel.savePosition` calls `LibraryViewModel+BookOperations.persistReadingPosition`, queuing a checkpoint and a package write.
    Keep both private and seal against late writes from `ReaderViewModel.close`.
33. `LibraryViewModel+Bookmarks.persistBook` saves row and record, `BookSettingsModel` calls `updateBook` and `LibraryViewModel+BookOperations.saveEPUBMetadata` can rewrite a file.
    Persist bookmarks, notes, settings and details only to the copy.
34. `TextSubstitutionService.saveRules` writes `substitutions.json` and wakes sync, and I found no book scope in `SubstitutionRule`.
    Add “This Book” rules to `Book` and `BookState` in `BookInfo`, applied after global rules for reading and `SpeechPreparationSettings.current` in `SpeechExportText`.
    Keep them on Save via `BookSharedValues`, separate from global Settings.
35. `BookTextEditor.edit` remembers one weak library and opens the Markdown file in another app.
    Keep an owner per edit, ask the listener to finish saving there and settle the watched file before close.
    Route `PhoneBookTextEditing.save` and `LibraryViewModel+TextEdits.commitTextEdit` to the same private owner.
36. `AudioEditorLauncher.edit` and `PhoneAudioEditorHub` can close a reader because `LibraryViewModel+AudioEditing.saveAudioEdits` refuses an open book.
    Transfer ownership first, keep `AudioBookPlace.package`, history and `AudioEditSetAside` private and reopen even on cancellation.
    Route its `LibraryPersistenceService.saveAndWait` and the one in `LibraryViewModel+OggConversion.commitConvertedFile` locally, keeping `convertOggBooksOnce` off these IDs.
37. `BookExportService.offer` makes names with `fileNameStem` from the title, so add no temporary prefix to the stored title.
    Keep explicit exports and isolate unfinished chapters from `SpeechExportStore.liveRoot`.
38. `ReaderViewModel.close` clears Now Playing and checks timer ownership, so retain sleep and remote commands through Save and release only this owner on close.
    Send “Temporary book” without title or author to `NowPlayingService.updateNowPlayingInfo` for the lock screen.

### Ways in and out

39. `ContentView` passes the picker, folder and Reading List choice to `LibraryViewModel+Import.importFiles`.
    `AppDelegate.application(_:open:)` sends Finder and Open With through `LibraryWindowRouter.route` to `ContentView.takeGlobalAction` and `importAndOpenFiles`.
    Keep those defaults and offer a temporary picker beside Import.
40. `ImportRequest` in `ImportDecision` defaults `appliesAfterImportingBehavior` to true, so `LibraryViewModel+Duplicates.originalFileQuestion` can delete originals and later volumes immediately.
    Force it off for temporary and Terminal requests through retries, password answers, nested archives and cancellation, supplying no deletable URL.
41. `FileImportService.beginStaging` calls `destinationPackageURL` under the real Library.
    Pass a private destination through `ImportRun` in `ImportFailure`, including `ImportScratchSpace.archiveExtractionFolder`, which can use the data drive.
    Reuse `publishReadableBook` and `writeVerifiedRecord` there, bypassing insertion by `LibraryViewModel+Import.completeSingleImportedBook`.
42. `LibraryViewModel+Import.openTMBPackage` can open a listed ID and `FileImportService+Packages.importTMBPackage` can reinstate a retired package.
    Require an independent, complete copy with a fresh ID, no links to originals and no feed links, store pointers or removal markers.
    Build a fresh record from checked fields because `Book.bookInfo` can refill a cleared feed link or web address from the old record.
43. `LibraryViewModel+Import.importsFolderOfBooks` asks about unpacked books versus everything and checks hashes, while `completeZIPImport` adds rows before the folder question.
    Keep input questions, passwords and limits, skip permanent duplicate and destination questions and let the listener pick one resulting book per temporary open.
44. `LibraryViewModel+Import.cancelImports` cancels queued work and withdraws decisions, but `ImportStaging.discard` removes only staging.
    Track published private copies until reader handoff and clean unclaimed ones on late cancellation.
45. `NewFromTextModel.flush` in `PhoneNewFromText` sends words to `TextDraftStore` in `TextDraft`.
    Give both apps private drafts, retaining typed work on failure, and use `FileImportService.importText` without `LibraryViewModel+Import.createBookFromText`’s permanent insertion.
46. `AddFromURLModel.add` in `AddFromURLSheet` checks existing addresses and calls `importWebDownload`.
    Skip that lookup and route `WebFetcher.fetch`’s `MachineLocalPaths.webDownloads` scratch into the session through extraction and reload, clearing it on every exit.
    `WebAddressDrop.validateDrop` excludes files, so offer the choice for web drops and accept file drops through the same route as the keyboard picker.

### The iPhone

47. `TextMouthSceneDelegate` sends URLs through `PhoneLifeCycle.sceneOpened` to `PhoneImportCopier.receiveOpenedFiles`.
    `PhoneImportHolding.route` imports without opening during playback, so ask Add to Library, Open Temporarily or Cancel before handoff and preserve playback until the new book plays.
48. `PhoneImportCopier.sweep` uses `PhoneSentFiles.settle` to remove Inbox items the saved library owns.
    Keep the source out of deletion and history, clear only private scratch and report any remaining Inbox copy.
    `PhoneImportCopyPlan.neededBytes` in `PhoneImportCopy` budgets twice the source size, so recheck space for expansion, edits and Save.
49. `PhoneSession.open` requires a library row, so resolve a private model for the reader factory and `PhoneReaderSheetContent`.
    `PhoneAppModel.path` calls `leaveReader` after navigation, which can leave audio playing.
    Decide before popping or replacing the screen, including a swipe or VoiceOver scrub.
50. `PhoneSession.closeReader` can shut both `current` and `listening`.
    Use `closeBook(id:)` for explicit Close and review a hidden reader before eviction, waiting to ask until the listener returns if playback ends in the background.
51. `PhoneSession.rememberForReopening` saves a UUID and `PhoneLifeCycle+Reopening.reopenAtLaunch` expects a listed book.
    Keep recovery and the interrupted-open check separate and flush in `PhoneAppModel` alongside `PhoneLifeCycle+Saving.flushPendingWrites`.
    Locking or switching apps never closes a book.

### What can survive on disk

52. `ReadingTextCache.storeInBackground` writes by ID, `FormattedBookSource` has `FormattedDocumentMapCache.shared` and `PhoneFileEditorDrafts.shared` writes drafts.
    Give these and `MachineLocalPaths`’ working copies, reading notes and audio checks private destinations or use memory.
53. `BookTextEditSessions.keepOldText` in `BookTextEditing` saves a `PlaceSnapshot`, and `RereadJournal.begin` and `AudioConversionJournal.begin` default to shared folders.
    `LibraryViewModel+Migration.sweepLeftoverTexts` can discard snapshots and held readings missing from its rows, so keep and recover journals and old text inside the session.
54. `FileImportService+Protected.publishLockedBook` writes a record and an empty chapter index.
    Retain `ReaderViewModel`’s index guard, `ReaderViewModel+SavedPlaces.capturedAnchor`’s exclusion and the limits in `BookTextEditSessions.canEditText` and `LibraryViewModel+Pictures.canDescribePictures`.
    Keep the encrypted file, unlock in memory, avoid saving decrypted text and ask again on recovery.
    The record can still reveal metadata, bookmark labels, notes and rules.
55. `ReaderViewModel+Unlock.openWithRememberedPassword` consumes a typed password by hash while `finishUnlock` and `LibraryViewModel+ProtectedImport.rememberImportPassword` can write Keychain.
    `LibraryViewModel+BookOperations.forgetPassword` checks just its model before `CredentialStores.forgetLater` in `CredentialStore`, risking a permanent twin’s password.
    Isolate typed passwords in memory, skip stored candidates and never remember or forget by hash, even in `LibraryViewModel+ProtectedImport.passwordWasRemoved`.
    Release `UnlockedSources` on close or transfer its hold with `moveHold` on Save, offering Remember only then.
56. `CollectionArchive` can make a `plainCopy` in `inScratchFolder` and `unlock` can store passwords, while `ProtectionRemoval.removePassword` writes plaintext.
    Explain when extraction or explicit removal of protection leaves a plain copy, even on Save, and confine all intermediate files to the session.
57. `ProtectionDetector.saveSoon` in `UnlockedSources` caches file details in `ProtectionLooks.json`, so keep probes in memory while preserving `Book+Protection.isProtectedForDisplay`.
    `DiagnosticLog.loggablePath` can expose names and `PhoneImportCopier.record` can record the source.
    `ReaderViewModel+SpeechRefusal.makeSpeechRefusalReport` takes title and chapter text.
    Withhold names, addresses and excerpts from diagnostics and histories, and keep reports private unless deliberately shared.

### Commands and speech

58. Extend `AddToLibraryChoice`, `AddToLibraryRunner.run` in `AddToLibraryHost`, both `AddToLibrarySheet.choose` and `PhoneAddToLibrarySheet.choose`, and `FileCommands` in `MenuCommands`.
    Put Open Temporary Book beside Import with choices for a file, folder, New from Text or a web address.
    Add Save to Library to File and the reader toolbar via `ReaderBookCommands` and to the iPhone toolbar and `PhoneReaderView.bookActionsMenu`.
59. `ShortcutAction.defaultBindings` in `KeyboardShortcut` uses Command-O, Shift-Command-O and Command-S.
    I found Option-Command-O for Open Temporary Book and Shift-Command-S for Save to Library free in both defaults, including `KeyBinding.systemCommands` and `PhoneShortcuts.admits`.
    Respect `ShortcutEdits.effectiveBindings` and test hardware, system shortcuts and user edits.
60. Follow `SettingsPolicy.importDeleteBehavior` through `ConfigService`’s choice reader and known keys, `SettingsViewModel`, `StorageSettingsView` and `PhoneSettingsView`.
    Offer Always Delete Silently, Ask If Changed (default) and Always Ask in both removal settings, with the selected value spoken.
61. `BookReaderWindowView.windowTitle` substitutes “Reading List” for “Book” before title and optional author.
    `PhoneReaderView.title` adds that prefix too, but `arrive` can pass the bare title to `PhoneAnnouncer.sayResult`.
    Say “Temporary book, [title]” once at the existing landing and use that prefix for the accessible title and braille.
62. Ask “Closing [title] will delete this temporary copy and its changes” with Save to Library, Delete and Cancel.
    Escape cancels without moving focus, and successful Save refreshes the title in place and announces “Saved [title] to the library”.
    After confirmed discard say “Temporary book closed” through `VoiceOverAnnouncer.announceAfterReaderCloses` or the phone announcer.
    Respect silent deletion but always report a failed save or cleanup.
    Use `InterfaceText.line` in wording types and translate all lines, including Terminal help, into the other 24 languages.

## What I would store

- Create a fresh UUID directory under `MachineLocalPaths.root` for each book, separate even from a custom data folder after resolving links and checking file identities.
  Require local storage, owner-only access and verified backup exclusion before copying, strengthening the best effort in `ImportScratchSpace.prepareFolder`.
  Refuse if those checks fail and check free space on each volume.
- For ordinary books this leaves readable source, `content.md`, `contentIndex.json`, edits, drafts and derivatives on disk while open.
  A versioned file beside the package holds the UUID, state, last durable revision, position and, during Save, target library identity and relative destination.
  Reconstruct one row from the package, use separate writers and tag every snapshot in memory to guard direct and queued writes.
- Mark the session as importing, then clean once the package verifies.
  Record an edit in progress atomically before writing, mark it changed before acknowledging success and restore the previous state only on a proven rollback.
  A bookmark, note, rule, edit to text, sound, details or book settings, or a requested replacement of text or descriptions counts, even if later undone.
  Reading, jumping, automatic analysis and moving the cursor do not count.
  Count text the listener creates in New from Text as changed from the start and protect unfinished typing and external edits.
- Before closing, collect edits and apply the setting once to the latest revision, leaving work running on Cancel and draining jobs before Save or Delete.
  For Quit, collect all answers before discarding anything and cancel termination on Cancel or a failed save.
  On Delete, seal the owner, drain writers and mark deleting durably before unlinking only verified children of this session without following links.
  After success no private directory, log entry identifying the book or app-owned cache should remain.
  Retry interrupted cleanup without reopening a deletion and never promise secure erasure of snapshots, exports, clipboard contents or another editor’s copies.
- On launch, settle Save first, discard verified clean and incomplete imports with no user work, and reopen changed books paused, one at a time on iPhone.
  Preserve unknown versions, damaged records, pending edits and interrupted opens for recovery without repeatedly opening a crashing book.
  A normal quit in silent mode discards changes, but an iOS kill has no close decision.

### Save without losing the place

1. Resolve a real destination folder, defaulting to the one Add came from or the library root.
   Recheck the duplicate choice since `Library.addBook` rejects a matching hash and `LibraryViewModel+Duplicates.keep` explicitly appends a second row.
2. Hold storage work, drain edits, record saving and copy a complete verified package to hidden staging on the destination volume.
   Validate `LibraryIdentity.read`, storage generation, free space, book ID and file ownership again, then publish under an unused name without replacing anything.
3. Publication commits the listener’s choice to keep the book, since an older build can adopt it from here.
   Use `LibraryViewModel+Duplicates.commitOnceSaved`’s order, writing the real index with `LibraryPersistenceService.saveAndWait` before exposing the row or waking sync.
   Flush the latest position at handoff and verify the stored result.
4. Before publication, a failed Save leaves the reader temporary.
   After publication, keep the private copy and report a pending save until the UUID, destination and revision agree.
   Reconcile before repair and supersede stale `LibraryPersistenceService.retryIndexWrite` snapshots so a delayed write cannot undo newer changes.
   Finish once, even if another launch adopted it, and preserve both copies for review on mismatch or missing media.
5. Mark saved, transfer the reader and any unlock, then remove only private leftovers.
   Close if the listener saved from the warning, stay open after the toolbar command and never discard work on a failed transfer.

## Who changes the library for `tmouth`

`TextMouthEntry.main` in `TextMouthApp` installs readers and exits through `TMouth.run` today.
`TMouthLibrary`’s `Shelf.books` decodes saved rows without starting the app, as [Terminal](../docs/architecture/terminal.md) describes.
Keep this for queries and start the matching Mac app without file arguments for a new request if necessary.
Wait for the app to be ready and fail on timeout without editing the index from the command.
A closed-app writer would have to duplicate launch repair, removal receipts and shutdown drains and race a simultaneous launch.

- `LibrarySessionLease.refreshFiles` skips local roots and `presentWarning` allows Continue on a shared one.
  `SyncFolderIO.coordinated` protects a file operation, `LibraryPersistenceService.saveQueue` orders one process and `otherWritersIndex` can preserve conflicting bytes.
  None excludes a second writer.
- Adapt `AudioEditHistoryStore.lockPackage`’s nonblocking `flock` to a stable library directory before any app instance starts its model.
  Keep the descriptor through final flush, acquire the new lock before switching roots and serialize requests with app mutations, rechecking generation after waits.
  Refuse command writes during repair, on unverified shared storage or with a competing instance, since an older build or another Mac need not honour the lock.
- I propose an owner-only Unix domain socket with versioned, bounded requests and replies and mutual checks of system-supplied user and executable identity.
  A web page has no such channel, but another app can launch the real `tmouth`, so neither a matching user nor `-y` grants authority.
  Let the listener approve an interactive request in the app, or start an authorized shell or script there, restricted by library, inputs and verbs.
  Give the launched process a short-lived permission through an inherited descriptor, never through arguments, logs or JSON.
  Require separate authorization for permanent deletion and fail an unauthorized `-y` without a prompt.
  Code entrusted with that descriptor shares its authority, and no command protocol protects files from a program already able to rewrite them directly.
- A web page could request a destructive URL and a local sender could forge a distributed notification.
  Apple Events would give an approved sender automation power and still require checking the request.
  Share app operations with FR128’s proposed App Intents, without exposing deletion through Shortcuts or accepting a file path as proof of permission.

### Proposed command contract

- `tmouth open BOOK` takes a UUID or one exact case-insensitive title as in `TMouthLibrary`.
  `open FILE` imports and opens, while `open --temporary FILE` uses a private copy.
  Refuse a file and title collision unless `--book` or `--file` resolves it.
  Fail a missing explicit path, use `--` before option-like names and `./-` for a file named dash.
  Reject `--data-dir` on writes even though `TMouth.Request.check` accepts it generally.
- Only a literal `-` selects standard input, as in `pbpaste | tmouth open -`, always temporary.
  Teach `TMouth.Request` to accept a lone dash and require nonterminal UTF-8 text without NUL, at least one nonspace character and at most 8 MiB or the lower document limit.
  Read bounded chunks, stop after 30 seconds idle or two minutes total and discard everything on cancellation, error or missing EOF.
  Only then use `--title` or “Piped text” with `TextImportPolicy.timestampedTitle` in `TextInputView`.
  Use `FileImportService.importText` and `PlainTextParser` by default, with `--from md` and `--from html` selecting the corresponding `MarkdownCacheService` paths via private files.
  Keep `FormattedTextLockdown.configuration`’s nonpersistent web view and disallow remote loads.
- `tmouth import FILE… [--folder NAME]` takes files or folders, resolves one existing destination and never moves or removes originals.
  Pass open files or checked directory handles, validate again at use, bound archive expansion and refuse links escaping the input.
  Ask in the app only with `--interactive`, otherwise return the choice needed and accept explicit `--braille-code`, `--as-books` or `--keep-both` on retry.
  Never take a password on the command line.
- Use `tmouth delete BOOK…` for removal as decided in FR132.
  Ask on the terminal for each title with its ID, action, shared files and sync consequences, defaulting to No and Move to Trash.
  `-f` (`--force`) deletes permanently, `-k` (`--keep-files`) removes just the listing, and only `-y` (`--yes`) skips questions, so `-fy` deletes permanently without asking.
  Reject conflicting modes, ambiguous titles (return IDs), repeats, missing permission, feed items and busy or open books, and require a terminal without `-y`.
- `LibraryViewModel+BookOperations.confirmRemoval` compares Settings and `FileImportService.deleteBookPackage` consults them again.
  Pass `RemovalMode` in `RemovalWording` through checks, operation and reply without changing preferences, refusing changed identity, sharing or sync terms after any wait.
  Reuse `LibraryViewModel+RemovalPreparation.whenReadyForRemoval`, `RecentlyDeletedBooks.removeWithFiles` and `FileImportService.managedPackageURLForDeletion` with explicit Trash or delete, never escalating a Trash failure.
  `LibraryViewModel.recentlyDeleted` is nil on Mac, and shared packages must stay for the remaining owner.
  For `-k` use `LibraryViewModel+BookOperations.removeBooksFromLibraryOnly`, explaining `LibraryPersistenceService.retirePackage` can keep the files but remove the record.
- Return 0 for all successful, 1 for failure, refusal, cancellation or partial completion and 2 for usage as in `TMouth.Failure`.
  Print title and ID or a reason for each input or resulting book using `TMouth.field`, send diagnostics to stderr and use `TMouth.json` for one stdout array in input order.
  Include request UUID, input number, title, book UUID, actual action, temporary status, success, stable error code and candidate IDs where applicable.
  Accept the returned UUID in `open --book` while the session exists and keep it as the library ID on Save.
  Confirm only after opening or durable writes, including the index, and distinguish a local removal from delivery to other devices.
  Accept a caller’s `--request-id`, journal affected IDs before mutation and let `tmouth status ID` check the outcome without replaying the action.
  Keep temporary results only in the session and return unknown for expired or missing requests.

### What the older commands lack

`TMouth.dispatch` and `Request` offer long flags only, so add `-h` for help and `-j` for existing JSON modes, preserving `--` and current output.
Give `TMouthReading.read` `-c` for chapter and support text on `-` there, in `info` and in `TMouthWriting.convert` with explicit output.
Give `convert` `-o`, `-t` and `-f` for its existing output, format and replace options, preserving `destination`’s library guard.
Add a folder filter to `TMouthLibrary`’s list and search and an optional hit limit beyond `Shelf.firstMatch`.
Add `-o` to `TMouthArchive.archive` extraction and keep archives seekable for validation.
Accept bounded `-` in `TMouthFeed.feed` with an explicit OPML choice since the filename currently decides.

## Pieces one agent could take

These are my estimates of changed Swift lines per piece, including 1,650–2,500 separately for Terminal, with prerequisites and proposed tests.
Use disposable libraries, injected failures and fake services, with interface tests that open and leave every new question and screen on both targets that offer it.
Keep temporary entry points private until T1–T12 work on both apps.

- T1, 350–500, gives the model a destination and private record, proving a second model, empty save and late checkpoint leave the real index byte-identical.
- T2, 400–550 after T1, stages files, folders and packages privately and tests cancellation at publication, path escapes and originals with Delete enabled.
- T3, 300–450 after T1, runs the reader privately and checks speech, pages, Go Back, audio, statistics, search, lists, sync and backup with two identical books.
- T4, 350–500 after T3, adds change tracking, settings and Mac close review, testing all choices, a cancelled multiwindow Quit and crash recovery.
- T5, 350–500 after T4, adds iPhone closure and recovery, testing Back, a scrub, lock, a second player and termination at every journal state.
- T6, 450–600 after T2 and T3, publishes Save and tests two volumes, full disk, unplug, duplicate, interrupted copy, adoption by the base build and retry.
- T7, 300–450 after T4–T6, hands off live readers, testing unchanged place, selection, timer, media keys, bookmarks and one saved row on both platforms.
- T8, 300–450 independently, adds book rules, testing reading, spoken export, record round trips and sync after Save with global rules unchanged.
- T9, 400–550 after T3 and T4, binds editors to owners and tests simultaneous edits, a late external save, audio cancellation and recovery of both journals.
- T10, 350–500 after T2 and T3, confines secrets and caches, testing a protected twin, plain archive scratch, password removal, cleanup failure and logs.
- T11, 350–500 after T3 and T10, connects long jobs and tests closing during OCR, transcription, descriptions, web reload, conversion and export.
- T12, 400–500 after T2–T11, connects menus, keys, text, URLs and sharing, testing cancellations, every arrival, VoiceOver speech and unchanged focus.
- C1, 450–650 independently, pairs the command with the writer, testing two launches, an untrusted sender, revoked permission, timeout and replay.
- C2, 350–500 after C1, opens and imports, testing collisions, folders, password refusal, partial JSON results, original files and a lost reply.
- C3, 250–400 after C2 and T12, opens temporary files and pipes, testing all formats, invalid input, both timeouts, size boundaries and ID through Save.
- C4, 350–550 after C1, deletes by mode, testing opposite Settings, prompts, `-fy`, failed Trash, shared packages, receipt failure and identity changes.
- C5, 250–400 independently, fills command flag gaps and tests existing output, option endings, limits and translated help.

## One question for the listener

On iPhone, should Back keep a temporary book playing or always close it?
I recommend keeping playback and offering Return to Temporary Book outside the lists, with Back closing a paused book and an explicit Close always ending it.
