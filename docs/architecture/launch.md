# Launch
<!-- id: launch; keys: startup, app start, applicationDidFinishLaunching, terminate, Command-Q; src:  -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

## The libraries' seams
<!-- id: launch-library-seams; keys: LaunchSeams, install, diagnostic log sink, first thing at launch, InterfaceText problems; src: TextMouth/App/LaunchSeams.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift, TextMouth/Platform/iOS/App/TextMouthAppDelegate.swift -->

On the Mac, [a Terminal command](terminal.md) branches off in `TextMouthEntry` before the app starts.
Both apps call `LaunchSeams.install()` before anything logs, in `TextMouthApp`'s initializer on the Mac and in `application(_:didFinishLaunchingWithOptions:)` on the iPhone.
It gives each library what only the app can do ([The libraries](libraries.md#what-stays-in-the-apps-and-the-seams)), and `InterfaceText.reportProblemsToDiagnosticLog()` follows it.
A line logged before the log's sink is installed is held in memory and written when it is.
It also arranges to [check watched preferences](state/preferences.md#how-a-stored-change-reaches-its-observers) when the app becomes active.
Each app installs Search Library's file access, `LibrarySearchFiles.install`, in the same launch code.

## Cloud services at app start
<!-- id: cloud-services-at-app-start; keys: iCloud, startup order, app init; src: TextMouth/Platform/macOS/App/TextMouthApp.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

TextMouthApp's initializer installs the real cloud services (CloudServices.installSystemServices) right after the seams: SwiftUI creates LibraryViewModel before applicationWillFinishLaunching, and the library's launch check uses them.

## The router before any window
<!-- id: router-before-any-window; keys: Finder open, open file, first window, LibraryWindowRouter; src: TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/LibraryWindowRouter.swift -->

AppDelegate.applicationWillFinishLaunching starts the router before any window exists, so a book Finder hands over waits for the first Library window instead of opening a second.

Two seconds after the launch `openLibraryWindowIfNoneCame()` asks for a Library window if neither one nor a reader has come (B388).
On GitHub's Mac none came when TextMouth had been started behind another app, was ended by force and was started behind again: 3 of 3 with the setting that keeps windows from coming back (`withoutRestoredWindows()`, B384), and 0 of 3 without it.
Without a window TextMouth would run unseen and hear no command from Terminal, since the first Library window starts `AppChannelListener`.

## The data directory's first location
<!-- id: data-directory-first-location; keys: data folder, library location, bookmark, renamed folder, remount; src: TextMouth/Services/StorageGeneration.swift, TextMouth/Services/TextMouthPaths.swift -->

The data directory's first location is decided when anything first asks for it (StorageBoundary.shared): TextMouthPaths.root(for:) names the folder the preferences hold, or the default location.
When a custom location is missing but its bookmark leads to a folder holding this library under another path, as after a rename or a remount under another name, that folder is the data directory, and the preferences name it from then on.

## The library view model's initializer
<!-- id: library-view-model-initializer; keys: Library Not Available, Try Again, sandbox migration, session lease, startup; src: TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Services/DataDirectoryMigrator.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift -->

LibraryViewModel's initializer copies a sandboxed release's data on first launch (through DataDirectoryMigrator, keeping the original), starts listening for the data directory's loss, and checks the data directory (checkDataDirectory), reading metadata only.
Nothing is created or loaded until the check finds the library: then startLibrary:
- creates the data directory's folders;
- records the library's identity;
- removes leftover extraction folders and temporary archive ZIPs a quit left behind;
- loads the library index (loadLibraryIndex);
- sweeps away the originals of recordings and edited audiobooks whose time is up, and then finishes [saves of edited audio](state/audio-edits.md#the-originals-and-the-original-policy) that were stopped with their audio in place (sweepAudioOriginalsAtLaunch);
- clears what the audio editor left in this Mac's caches when TextMouth last ended with editors open (removeStaleAudioEditCachesInBackground);
- starts the background work below;
- and begins the session lease.

Otherwise every Library window shows Library Not Available, and the Try Again that first finds the library runs startLibrary.

## Loading the library and feeds
<!-- id: loading-library-feeds; keys: index repair, orphan, adopt packages, dataless, recovery, library.json; src: TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

Loading reads library.json and every feed's own index, the feeds' rows onto the library's feed shelf (see [The reading list and feed items](state/library-index-reading-feeds.md)), and repairs the index against the disk (migrateOldBooksIfNeeded):
- a library folder that a stop left hidden between the two steps of a respelling gets its name back (`TextMouthPaths.undoStoppedRespellings(in:)`, FU87): it is named `.textmouth-rename-` and its own name; where a folder of that name is there again, both stay;
- every feed item's row waits on the shelf meanwhile;
- books removed with Remove from Library Only stay out;
- the books the checkpoint journal names take the newer reading positions their records hold (adoptNewerRecordedPositions);
- equivalent folder rows merge;
- stale file paths are fixed;
- a book's own file (`unlockFile(of:)`), and in the background every file in the packages of audiobooks, braille, DAISY, Kindle, and RTFD books (`unlockPackages(of:)`, FU97), that is locked in Finder is unlocked: only inside the library's own packages, never behind a symbolic link;
- a read-only folder in the same packages is made writable then too, but no read-only file (B340);
- legacy books move into packages, and [packages that two books shared](state/shared-packages.md) are separated; a package that a stopped run left is found by its ending, the book's ID, whatever an older version made of the title (`TextMouthPaths.ownTMBName`, B84);
- `PACKAGE_FOLLOWED` records a package found after an interrupted move.
  Its folder row follows too when the books moved together and none from elsewhere joined them.
  `FEED_FOLDERS_LISTED_AGAIN` counts folders restored from subscriptions saved before their first index write.
- misplaced packages move into their folders;
- packages missing from the index are adopted;
  - one in the cloud stays out, and so does one whose record is there and can't be read, with one ORPHAN_RECORD_UNREADABLE line; while the index can't be read, the Rebuild choice says how many stayed out, a folder that can't be listed counted as one (`LibraryIndexRecovery.leftOut`);
  - one whose record names the ID of a book the library lists is left as it is, unadopted and unwritten, as the old copy Replace Existing sent to the Trash is once Finder puts it back, with one ORPHAN_ID_LISTED line (ST04, in [Imports: duplicates](state/imports-duplicates.md));
  - a copy of a book that the library listed before the walk stays out, by its checksum (ORPHAN_COPY_LISTED), and two copies that the walk itself finds are both listed;
- the feed items whose files are here join the books (joinFeedItems);
- and the result is saved.

Every check and read of the repair leaves dataless files in the cloud, and nothing is moved, rewritten, adopted, separated, relocated, or taken out on the strength of a check that met a dataless folder or a read that was refused.
One MAINTENANCE_SKIPPED_IN_CLOUD line counts the books left as they were.
The look for a removal marker, which is almost always absent, stops at the first folder above it that is there and not dataless, the package itself, rather than asking every folder up to the data directory.
An unreadable index skips all of this and enters recovery instead (see [Index-write suspension](state/library-index.md)).
- Library sync: once the library is loaded, LibraryViewModel hands SyncCenter the library (install(host:dataDirectory:)); with no sync folder set up it does nothing, and otherwise it starts the launch sync ([Library sync](state/library-sync.md)).

## Recently Deleted
<!-- id: phone-removal-receipts; keys: removing.json, entry.json, deleting.json, recover; src: TextMouth/Services/RecentlyDeleted.swift, TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Models/RemovalWording.swift -->

Only the phone installs `RecentlyDeletedBooks`.
On the phone every question before a deletion ends with `RemovalText.playbackStops(title:)` while the playing book is among its books, since its reader closes first (`LibraryViewModel.deletionMessage(_:deleting:)`).
So do the hints of Replace Existing and Remove Download (B192).
Each removal that takes a book's files owns a new directory under `RecentlyDeleted`, even for a book removed twice.
A book whose package another one still uses leaves none (see [Books that share a package](state/shared-packages.md#what-a-removal-takes)).
`removing.json` records the book, folder ID, path within the package and deadline before the rename.
A successful index save for the batch lets the store commit the receipt as `entry.json`.
A failed save leaves a pending receipt for retry before recovery or erasure.
Recovery records the return path before moving the package and publishes the same book ID.
A listed ID blocks recovery, even a shelved feed item's or an unreadable row's, and so does a row that owns the package's old place; a matching file hash alone does not.
Recovery answers a duplicate's open question, and takes its mark off just before the move (`DuplicateQuestionMarker`, B309).
The original folder follows its ID through renames, falling back to the root.
A receipt is rewritten by a draft beside the copies and a rename, so a stop halfway never leaves a copy that can only be erased.
Permanent deletion uses `deleting.json`.
Erasure runs off the main actor, and automatic expiry waits while the list is open.
One look at the clock erases nothing: the first sweep past a deadline notes its date in the receipt (`dueSince`), and a sweep at least a week later erases the copy.
The present choice can lengthen a copy's deadline, never shorten it (`RecentlyDeleted.keeping`).

## Interrupted removals on the iPhone
<!-- id: launch-removed-books; keys: Recently Deleted, receipts; src: TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/RecentlyDeleted.swift -->

`migrateOldBooksIfNeeded` reconciles [removal and recovery receipts](#recently-deleted) before adopting unlisted packages.
It waits for checkpoint repair and a successful index save outside index recovery before finishing the receipts.
Saving earlier could clear another reader's journal.

## Background book maintenance
<!-- id: background-book-maintenance; keys: Books Finished, metadata refresh, text anchors, statistics, hand-edited title, caches; src: TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/RereadJournal.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+TextAnchors.swift, TextMouth/ViewModels/LibraryViewModel+ManifestEdits.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/Services/ReadingStatsService.swift -->

LibraryViewModel then brings every book up to date in the background (updateContentCachesAndStatistics).
Before any background pass or reader looks at the text, `settleStoppedRereads(access:)` recovers [interrupted writes](state/text-caches-rereads-edits.md) on the calling thread.
After the metadata refresh, `captureMissingTextAnchors` finds the words of places saved before anchors, followed by the [text cache checks](state/text-caches.md) and then statistics.
It leaves books whose files are in the cloud as they are.
The batch finds the books whose caches need work off the main thread (booksNeedingCacheUpdate, on a utility queue), and starts on the main actor once it has them.
Once that maintenance has ended, and only when the statistics were read from their file (ReadingStatsService.statsReadFromFile), the library puts each book Books Finished counts whose row reads 100 percent (99.5 or more, rowsHundredPercent) exactly at its end.
It does so once on each Mac (moveFinishedBooksToTheirEndsOnce, P07; the preference library.finishedBooksAtEndVersion, kept on this Mac alone).
Over stand-ins for a missing, unreadable, cloud-only, or unavailable file nothing is moved, recorded, or logged, and a later launch makes the move.
The move reads each book's content index off the main thread, with dataless files left in the cloud, and saves the end through persistReadingPosition(bookID:position:markingOpened: false), as a reader saves a place but keeping the book's lastOpened in its row and record.
Library.updateReadingPosition(bookID:position:markingOpened:)'s default dates a reader's save as an opening.
A book whose record or index is only in the cloud, or that a reader has open or opens meanwhile, keeps its place, and the move is recorded as made only once none waits, so a later launch makes it then; a book whose index disagrees with its row's measure is left.
One FINISHED_BOOKS_AT_END line counts what it did.
First, once for each library on this Mac, keepHandEditedTitlesInManifestsOnce writes each book of tracks' hand-edited title, author, series, number, and narrator into its manifest where the manifest gives another, on the manifest sessions' queue, before any look.
Until it is recorded (library.manifestHandEditsKeptVersion, keyed by the library's identity), each look keeps its book's hand edits first.
A manifest that can't take them now leaves only its own book waiting (the same key with .waiting), so a later edit of any other manifest stands (FU100).
Each look then writes what its manifest is owed (BookManifestEditSessions.settleOwedFields(of:adding:isDataless:), ManifestOwedFields; package records) before it compares, so a title, an author, or a detail that the manifest could not take stands over its stale value.
A protected book (see [Password-protected books](state/protected-books.md)) is skipped by every pass here, silently; each check of one is asked last, and a background look at every file (lookForProtectedBooks) keeps its answers in this Mac's caches.
Before the metadata refresh, it takes the edits of audiobooks' manifests made while TextMouth was closed or on another Mac (takeOutsideManifestEdits, FR18), one book at a time on a utility queue, leaving books whose files are in the cloud as they are.

### A book that ended TextMouth as it was read
<!-- id: book-that-ended-textmouth; keys: B298, crash loop, ReadingNotes.whileReading, closedTextMouth, closedWhileReading; src: TextMouth/Services/RereadFailure.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouth/ViewModels/LibraryViewModel+ManifestEdits.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouthProductionTests/RefusedRereadTests.swift -->

A file that ends TextMouth as a pass reads it would end every launch.
- `ReadingNotes.whileReading(_:_:)` keeps a note in this device's Reading Notes folder while such a file is read, naming this TextMouth, the system, and the file's size and date.
- `tellOfBooksThatClosedTextMouth()` names the books of the notes left, once, before the first pass reads any.
- Each pass asks `ReadingNotes.closedTextMouth(_:)` before it reads a book: the analysis, the text caches, the metadata refresh, and the manifests.
  `readTextAgain` asks it for a reading nobody chose, so the passes that follow the column names and Documents switches, and a sync, leave the book too.
- `leave()` removes this run's notes at a quit, and as the iPhone's app leaves the screen, since the system may end it there.
  The memory guard's quit keeps them, because the reading may have taken the memory.
- Two books are read at once, so one that only stood beside the other may be left alone too.

A new pass that reads books' files by itself needs both calls.

## Search Library preparation
<!-- id: search-library-preparation; keys: search index, Low Power Mode, background priority, text search; src: TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Search/LibrarySearchPreparer.swift -->

When every pass that rebuilds books' texts has ended, LibraryViewModel.startupMaintenanceDidEnd() starts Search Library's background preparation (LibrarySearchPreparation.shared.libraryIsReady(books:moves:); see [Search Library's search texts](state/search-library.md)).
It is a pass that makes the search text of each book that has none or whose text changed, two books at a time at background priority, held back while the data directory moves, and not run in Low Power Mode or in a process hosting tests.

## Starting the feed engine
<!-- id: starting-feed-engine; keys: podcast, RSS, feed refresh, downloads, Trash, Removal Behavior; src: TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/LibraryViewModel+FeedItemMove.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Models/FeedSettings.swift, TextMouth/Models/Feed.swift -->

startLibrary also starts the feed engine in the background (startFeeds, FeedCenter.start(library:)):
- it moves the feed settings that the List and download choice retired to the choice, once, before anything reads it (FeedSettings.moveToItemPolicyIfNeeded(in:));
- reads every feed's record off the main thread, moving a feed's retired kept-entries number to a choice of its own (moveKeptEntriesOverrides());
- reads this Mac's fetch details;
- and sweeps away what interrupted downloads left.

Then, outside a process hosting tests, it:
- sends the hidden .removing- folders a Delete Download cut short left in the feeds' own folders to the Trash, or deletes them, as Removal Behavior says (sweepRemovalHolders(), through FeedItemPackage.removalHolders(in:));
  - it runs only while feedLibraryIsComplete, so never while the library index is recovered;
  - FeedItemPackage.removalHolder(for:beside:) names holders `.removing-<book ID>-<UUID>`;
  - and sweepHolder(_:puttingBackInto:remove:) puts back what a still-downloaded row's package lacks (packageWaitingForItsFiles) and sends the rest through FeedEnvironment.removeItem folder by folder (HolderSweep);
  - it logs FEED_HELD_ASIDE_SWEPT, or FEED_HELD_ASIDE_LEFT for one left for the next launch;
- asks again for the downloads under way or waiting when TextMouth last quit (resumeDownloadsSavedAtQuit);
- deletes the played downloads that are due;
- runs the newest-N rule's first pass over every feed (see [List and download choice, newest-N rule](state/feeds-interface.md));
- watches feedItems and feedNewestCount for the rule (itemPolicyChanged(for:));
- refreshes every feed when feedRefreshAtLaunch is on;
- and refreshes them again every feedRefreshIntervalHours, never holding the library back.

Once the records have loaded, the library:
- moves the downloads made before FR11 into their feeds' own folders;
- returns to the library, as books, the downloads of each feed whose folder is here while its record is gone;
- and marks downloaded again the items an older TextMouth marked otherwise whose files are on this Mac (moveFeedDownloadsOnceRecordsLoad(); see [The reading list and feed items](state/library-index-reading-feeds.md)).

## Settings, config.json, and shortcuts
<!-- id: settings-config-json-shortcuts; keys: preferences, keyboard shortcuts, config file, old form; src: TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Services/ConfigService.swift, TextMouth/Services/KeyboardShortcutManager.swift -->

SettingsViewModel's initializer applies config.json, reconciles it with the preferences, and starts ConfigService watching the file.
Before it applies the file (applyFileAtLaunch), the first launch whose preferences hold no record of the shortcuts the user edited makes one from the shortcuts saved before (KeyboardShortcutManager.moveSavedShortcutsIfNeeded; see [Keyboard shortcuts](state/preferences-shortcuts.md)).
A config.json with no "default…" entry and no object is in the old form, and is read after the move as the move reads it: a list equal to its action's default edits nothing (KeyboardShortcutManager.adopt(_:in:)); a hand-written file of only lists is read the same way.
While the data directory is unavailable, ConfigService reads, writes, and watches nothing, and it reconciles the file once the library is back.

## Memory guard and converter sweep
<!-- id: memory-guard-converter-sweep; keys: afconvert, working folders, afinfo, braille tables, leftover processes, staging folders; src: TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/PlaybackMemoryGuard.swift, TextMouth/Platform/macOS/Services/OrphanedConversionSweep.swift, TextMouth/Platform/macOS/Services/WatchedProcess.swift, TextMouth/Services/MigrationStagingLeftovers.swift, TextMouth/Parsers/BrailleTableCatalog.swift -->

applicationDidFinishLaunching:
- tells of a quit to protect the Mac (PlaybackMemoryGuard.tellOfAQuitToProtectTheMac);
- begins the memory guard's readings (PlaybackMemoryGuard.shared.beginWatching());
- sweeps in the background the converters an earlier TextMouth left running (see [Imports: audio](state/imports-audio.md)):
  - OrphanedConversionSweep.sweepInBackground(), REV17a, for afconvert;
  - sweepWorkingFoldersInBackground(), for old working folders;
  - and sweepAfinfoInBackground(), FMT09, for afinfo and its captured-output files;
- sweeps in the background the hidden staging folders that moves of the data directory left (MigrationStagingLeftovers.sweepInBackground(); see [The data directory](state/data-directory.md));
- and reads this Mac's braille tables in the background (BrailleTableCatalog.loadInBackground(); see Braille files, in [Imports: braille tables and the translator](state/imports-braille-tables.md)).

The AppDelegate's applicationShouldTerminate lets the guard's quit through with no questions (B07), and applicationWillTerminate ends every converting child (WatchedProcess.terminateAll()).
The rest of a quit is in the next bullet.

## Quitting the app
<!-- id: quitting-app; keys: terminate, Command-Q, applicationShouldTerminate, log out, shut down; src: TextMouth/Platform/macOS/App/AppDelegate.swift -->

A quit (AppDelegate.applicationShouldTerminate; 0.4.4).
It answers in this order, and the saved and unsaved questions it asks are in [Saving failures](state/saving-failures.md).


### The order the quit answers in
<!-- id: order-quit-answers; keys: Quit Anyway, unsaved changes, Record window, audio editor, terminateLater; src: TextMouth/App/QuitFinisher.swift, TextMouth/App/UnsavedChangesTermination.swift, TextMouth/Services/PlaybackMemoryGuard.swift, TextMouth/App/QuitReason.swift, TextMouth/App/QuitRequest.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

The memory guard's quit goes through at once, with no questions (PlaybackMemoryGuard.shared.isQuittingToProtectTheMac, B07).

The system ending the session comes next (QuitReason.currentRequestEndsTheSession).
If work is already being finished for the person's quit, it is answered .terminateLater, says the same words again, and is replied to when that work ends (QuitFinisher.answerSessionEnd).

A request that comes while that work is being finished is cancelled and says the same words again (QuitFinisher.answerRepeatedRequest), so a second Command-Q or the Dock's Quit never cuts the work off and never goes unanswered.

Step 0 is next: a library move that is copying is stopped, the Record window asks about a take it holds, and each audio editor with unsaved edits asks Save, Discard, or Cancel.
Each cancels this request and asks to quit again (QuitRequest.ask()) once it is answered.
If the request that follows a wait is cancelled here, the Quit Anyway kept for it is forgotten (UnsavedChangesTerminationGuard.forgetQuitAnyway()).

Then the unsaved-changes guard flushes what is pending and, with nothing unsaved or Quit Anyway chosen, lets step 4 answer (UnsavedChangesTerminationGuard.reply(whenQuitting:)).

### Step 4, the work a quit must not cut off
<!-- id: step-4-work-quit-must; keys: feed downloads, feed records, text re-reads, speech exports, picture descriptions, wait limits; src: TextMouth/App/QuitHold.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Services/SpeechExport/SpeechExportsUnderWay.swift -->

Step 4 is the work a quit must not cut off, which is one list of QuitHold.Work (AppDelegate.heldWork), each with a kind, a longest wait, and a phrase for what it is doing:
- "feed downloads" keep their place, for 3 seconds at most (FeedQuitHold.longestWait), saying "keeping the place of your feed downloads for next time".
- "text re-reads" finish a book's text that is being read again, for 10 seconds at most (TextRereads.longestQuitWait), saying "reading a book's text again", or "reading the text of 3 books again" when several run.
  A password being taken off a book counts as one, and is said as "removing a book's password".
- "speech exports" stop with their finished chapters kept, for 5 seconds at most (SpeechExportsUnderWay.longestQuitWait), saying "stopping a speech export with the chapters it finished kept", or "stopping 2 speech exports with the chapters they finished kept" when several run.
- "picture descriptions" stop as Cancel stops them, and save what they have, for 10 seconds at most (PictureDescriptionJobs.longestQuitWait), saying "saving the picture descriptions written so far".
- "feed records" finish the feed changes still queued to write, for 10 seconds at most (FeedStore.longestQuitWait, FeedStore.quitWork(longestWait:)), saying "saving the changes to your feed subscriptions"; one it gives up on is reported as unsaved first (QuitHold.Work.gaveUp), with no Retry.
- "sync" records the last changes, such as the place just left, and copies them into the sync folder, for 2 seconds at most (SyncCenter.quitWork(), B299).
  It runs only while a change waits that no sync has sent, and its phrase is empty, so the quit says nothing of it and shows no panel for it alone.
- The phrase is read when the quit is asked, not when the work is made, so a count is right.

### Holding a quit for unfinished work
<!-- id: holding-quit-unfinished-work; keys: Quitting TextMouth panel, VoiceOver announcement, 40 seconds, terminateCancel; src: TextMouth/App/QuitFinisher.swift, TextMouth/App/QuitHold.swift, TextMouth/App/QuitRequest.swift, TextMouth/Platform/macOS/Views/QuitNotice.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

A quit the person asks for while any of that work runs is cancelled, not left pending (QuitFinisher.finish(_:) returns true, and the delegate answers .terminateCancel).
TextMouth then says what it is finishing and that it will quit, ends each piece of work in turn, each for at most its longest wait (QuitHold.end(_:)), and asks to quit again (QuitRequest.ask()).
Nothing here waits longer than the sum of the waits, 40 seconds, so work that cannot end never keeps TextMouth open.

The request that follows the work is told which kinds of work were waited for (QuitFinisher.takeFinished()), and goes ahead without waiting for those kinds again, even when the work gave up waiting, so it cannot loop.
A kind that began while TextMouth was waiting is waited for, once.

The words are one sentence in two places, QuitHoldWording: the panel titled "Quitting TextMouth" (QuitNotice, ordered to the front without taking the keyboard from the window the person is in) and a VoiceOver announcement from that panel.
They are "TextMouth is finishing up before it quits: " followed by the phrases, joined as "a", "a and b", or "a, b, and c", and then " It quits when that is done."
The panel comes down before the quit is asked again.

With no such work running, step 4 answers .terminateNow and the quit goes ahead.

### Telling the system's quit from the person's
<!-- id: telling-system-quit-from-person; keys: log out, restart, shut down, Apple event, Dock Quit, willPowerOff; src: TextMouth/App/QuitReason.swift, TextMouth/App/QuitHold.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

The system ending the session (log out, restart, or shut down) is never cancelled, since a cancel would stop it.
It is answered .terminateLater with the same words, and the reply is given when each piece of work has ended or had its longest wait (QuitHold.hold(_:reply:)).
Step 0's questions and the unsaved-changes prompt still meet it, and cancel it, which stops the log out.

QuitReason (App/QuitReason.swift) tells the two apart.
It reads the quit Apple event under the SDK's own keyword, AEKeyword(kAEQuitReason), which is 'why?'
(0x7768793F), as an attribute or as a parameter, since AERegistry.h does not say which loginwindow uses.
The reasons that end the session are kAELogOut, kAEReallyLogOut, kAERestart, and kAEShutDown.

A shut down or restart also posts NSWorkspace.willPowerOffNotification, which AppDelegate starts watching at launch (QuitReason.startWatchingForPowerOff()).
A quit within 120 seconds of it (QuitReason.powerOffWindow) counts as the system's too, in case the event names no reason.
A person who cancels the shut down and presses Command-Q within those 120 seconds is held with .terminateLater instead of cancelled, and still quits.

Command-Q, the Quit menu item, and a call to terminate carry no Apple event.
The Dock's Quit carries one without a session-ending reason, so it is the person's quit.

### Asking to quit again
<!-- id: asking-quit-again; keys: terminate(, source scan, quit-ok, run loop timer, Retry; src: TextMouth/App/QuitRequest.swift, TextMouthProductionTests/QuitWhileHeldTests.swift, Scripts/test/quit-while-held.py -->

Every ask to quit again goes through QuitRequest.ask() (App/QuitRequest.swift): Quit Anyway, Retry, the editors' and the Record window's answers, the end of a library move, Quit in the data-directory screens, the session lease, a relaunch, and the finisher's own.
It schedules terminate(_:) on the main run loop as a timer in the common modes, and under hosted tests it only counts the request (QuitRequest.heldBackUnderTest) and quits nothing.
The memory guard keeps its direct call, since the delegate answers it at once.

A source scan keeps it so.
Any line that calls terminate(, names terminate in a #selector, or calls exit( or _exit( fails the scan unless that same line contains quit-ok: and a reason after it, in a comment, as the helper's own call does.
The mark exempts that line only, never a whole file, and a mark anywhere on the line counts.
The scan runs in QuitWhileHeldTests.testNoSourceAsksAppKitToQuitExceptTheHelperAndTheMemoryGuard and in Scripts/test/quit-while-held.py (see [Reusable test tools](../developer/testing-tools.md)).
Only TextMouth/ is scanned, and it does not find forceTerminate(), a Selector("terminate:") built from a string, abort(), or kill(.

### Two AppKit facts behind the design
<!-- id: two-appkit-facts-behind-design; keys: main queue, probe, second terminate, pending reply; src: TextMouth/App/QuitRequest.swift, Scripts/test/quit-while-held.py -->

Two AppKit facts, shown by probes in real AppKit (Scripts/test/quit-while-held.py), are why it is built this way:
- A quit asked again from a main-queue block or a main-actor Task while a reply is pending never ends: AppKit waits for the reply inside the main queue's drain, which runs no main-queue work, so the hold's own Task never starts.
  A run-loop timer fires outside the drain, which is why QuitRequest.ask() uses one.
- A second terminate while a reply is pending quits at once, without asking the delegate, so a person's second Command-Q or the Dock's Quit would cut the work off.
  A cancelled quit does ask the delegate again, which is why the person's quit is cancelled while the work is finished.

## Ogg conversion at launch
<!-- id: ogg-conversion-at-launch; keys: Ogg, Vorbis, audio conversion, once per library; src: TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/ViewModels/OggConversionProgress.swift -->

convertOggBooksOnce runs beside the launch passes, once per library (preference `library.oggAudioConvertedVersion.<identity>`), a book at a time through OggConversionProgress.enqueue, each committed on the manifest sessions' queue (B06).
It goes by the files' names (`ImportAudioConverter.isOgg(_:)`): any other file that holds Opus or Vorbis waits for its book's first Play (see [A library book's audio converted](state/imports-audio-temporary-names.md#a-library-books-audio-converted)).

