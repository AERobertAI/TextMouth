# Feeds
<!-- id: feeds; keys: podcast, RSS, Atom, article feed, subscription, FeedCenter; src: TextMouth/Services/Feeds/FeedCenter.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Feed records
<!-- id: feed-records; keys: FeedRecord, FeedEvent, Feeds/<id>.json, podcast, subscription store, FeedPaths; src: TextMouth/Models/Feed.swift, TextMouth/Models/FeedItem.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/Feeds/FeedReconciler.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedCenter+DeleteFeed.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/LibraryViewModel+DeleteFeed.swift, TextMouth/Feeds/FeedParser.swift, TextMouth/ViewModels/LibraryViewModel+FeedDownloadReturn.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/Services/PersistenceFailureCenter.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift -->

A `Feed` and each `FeedItem` keep the joined `author` and, for several names, the ordered `authors`.
A fresh listing supplies the separate names for an older record.
A refresh that omits the feed's own credit leaves both of its fields alone.

- Owner: FeedStore, on the main actor, inside FeedCenter.shared.
  Each subscription's record (FeedRecord, in format FeedRecord.currentFormatVersion, 1) holds the Feed:
  - its address, title, folder by ID, the newest item date, after which an item is new, whether it uses plain http, its size as its last read found it, its own List and download choice and delete-after override,
  - the date the listener unsubscribed, nil while subscribed (Feed.unsubscribedDate, written only once set, read through Feed.isSubscribed),
  - and, until the move to the choice clears it, a retired kept-entries number,
  - and its items, newest first (FeedItem, each with its download's state, who asked for its download last, when it played, when its download was deleted, and when the item was deleted).
  An item's state may be inLibrary(bookID:), once Move to Library… made its download a book of the library's own: FeedItemState.libraryBookID reads it, linkedBookID either kind, and bookID stays a download's alone.
  An item In Library is always listed, never new, not counted as a download, and counted among the newest N items.
  The size, Feed.entryTotal, counts the entries the feed lists, each once, those the listener deleted included, and says whether the feed lists more than the 2,000 the parser reads (listsMore, FeedParser.maximumItems).
  An older record loads without it.
  It is one file in the data directory's Feeds folder, `Feeds/<feed ID>.json` (FeedPaths), with sorted keys, ISO 8601 dates and no indentation.
  The file's name decides the feed's ID, so a sync service's conflict copy is never read.
  Beside it, `Feeds/<feed ID>/` holds:
  - the feed's downloaded items' packages and its own index of them, which the library model owns ([Feed items](library-index-reading-feeds.md)),
  - and, hidden, a kept package set aside while a download replaces it (.replaced- and the package's name)
  - and, in a library in the cloud, the notes of launches that found the record missing (.record-absent- followed by a Mac's ID and a launch's, FeedRecordAbsence).

### Who may write feed records
<!-- id: feed-record-writers; keys: FeedReconciler, Retry; src: TextMouth/Services/Feeds/FeedReconciler.swift, TextMouth/Services/Feeds/FeedStore.swift -->

- Who may write it:
  - FeedCenter's operations (subscribing, unsubscribing and resubscribing, a feed's folder and its own settings, marking an item played or unplayed, or every item played, deleting a download or an item, and deleting the feed),
  - FeedReconciler's merges of a refresh,
    - each of which records the feed's size before the kept-entries rule, whose number is now the feed's listing,
    - and keeps, beside the newest, every item downloaded, downloading, moved, played or deleted, or whose row the library keeps after its file went (FeedReconciler.kept, keepingRecordsOf:),
  - the download manager,
  - the lifecycle of played downloads,
  - the newest-N rule and the move to the List and download choice ([List and download choice, newest-N rule](feeds-interface.md)),
  - and Move to Library…, which marks an item In Library ([Feed items](library-index-reading-feeds.md)).
  Each durable change is written atomically on the store's serial queue, as storage work (StorageWork.savingFeeds), so a data-directory move waits for it.
  A download's progress is never written: an item downloading or waiting is written as not downloaded (FeedRecord.durable).
  A change of a feed's own voice, speed, or pitch is written once none has come for half a second (`update(_:onceSettled:_:)`), since a record can be megabytes; `writeWhatSettles()` begins that write at once, for a flush and a quit.
  While the data directory is unavailable, or after a write fails (FEED_RECORD_SAVE_FAILED), the change waits in memory, written with the feed's next change or once the data directory is back.
  A failed write is reported to PersistenceFailureCenter under feed subscriptions (feedRecords, keyed by the feed).
  Retry runs the current change on the serial queue after earlier writes, waiting out held storage work ([saving failures](saving-failures.md)).
  A successful write settles the failure, but not for a change that came after it was asked for (`changesUnderWay`).
  `FeedEnvironment.failureCenter` lets tests supply their own center.
- How others observe it: FeedCenter republishes every change of the records and the fetch details, publishes the feeds refreshing (refreshingFeedIDs), and sends FeedEvent values:
  - a subscription, a refresh's end, the end of a refresh of every feed, a download's start, end, failure, or cancelling (downloadCancelled(feedID:itemID:)),
  - and a change of the List and download choice taking effect, itemPolicyApplied(global:feedIDs:),
  - which the interface reads ([The feed reader's interface](feeds-interface.md)).
  A corrupt record is preserved (`FEED_RECORD_UNREADABLE`).
  Incomplete reads or cloud records block feed sync through `canSyncRecords`.

### Deleting a feed
<!-- id: feed-record-deletion; keys: Delete Feed, recordStayed, removalSaved, unsavedFeedIDs, Retry, unlink; src: TextMouth/Services/Feeds/FeedCenter+DeleteFeed.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/Feeds/FeedCenter+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/LibraryViewModel+DeleteFeed.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

`FeedCenter.deleteFeed` works on subscribed and unsubscribed feeds alike.
`mayDelete` checks for busy downloads before and after the wait for imports.
During the wait, the feed takes no downloads and queued rule removals finish.
A synced deletion waits for the same work as the [sweep](#played-downloads-and-their-deletion).

1. `removeFeedFiles` writes the indexes before removing the downloads and kept packages under the listener's removal setting.
   A failed index write leaves the packages alone.
   A failed package removal keeps the feed with what remains.
   An item moved to the library has no feed link and stays.
2. `removeFeedFolder` removes `Feeds/<feed ID>/` with its index, unless an unreadable row (V03) or a package is left in it.
   Removing the record first could let the next launch return the downloads as books.
3. `FeedStore.remove` takes the row off screen and queues deletion of the record.
   `Change.perform` uses `unlink` so a directory in the record's place survives.
   An absent file counts as success.
4. After `flush`, a pending deletion throws `FeedDeleteError.recordStayed`.
   Only success proceeds to remove the fetch details and, if empty, the library folder.
   A deletion from sync leaves the library folder to its own keys.

While deletion waits or has failed, `removing` keeps the feed in memory and `feedsForSync` still includes it when records can sync.
`unsavedFeedIDs` prevents acknowledgement and `isRemoving` blocks recreation by a merge already under way.
An earlier write's outcome cannot settle the deletion.
Retry and the return of the data directory repeat just the record deletion.
Success clears the pending feed and `removalSaved` schedules recording, so only then can sync send the removal.
Unsubscribe writes a record and keeps the feed.

## This Mac's fetch details
<!-- id: this-mac-fetch-details; keys: ETag, Last-Modified, If-None-Match, 304, conditional request, machine-local; src: TextMouth/Services/Feeds/FeedFetchState.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/Feeds/FeedRefresher.swift, TextMouth/Services/Feeds/FeedCenter.swift -->

- Owner: FeedFetchStates, on the main actor: for each feed,
  - the ETag and Last-Modified date a refresh sends back, the SHA-256 digest of the body last read, the number of entries kept when it was merged,
  - the last check and the last success, the last failure's sentence, and whether the server said the feed is gone.
  One file per feed in this Mac's Caches folder (MachineLocalPaths.feedCaches, `Fetch State/<feed ID>.json`), written on a serial queue of its own and never synced.
  A feed whose file is missing or can't be read is read whole once.
  The file also holds a digest of the address it is for, and the record's `mergeID`, which never syncs, and updatedDate after the last body's merge (recordMergeID, recordUpdatedDateOfLastBody).
  For another address, `forAddress(_:)` keeps only the time of the last success.
  The last body counts only while the loaded record has that ID and, to the whole second, that date (lastBodyIsMerged(into:)), so a merge whose write was lost never hides its new episodes.
  A merge that changed nothing keeps the ID, and one that changed no item the date.
- Who may write it: the refresher after each check, and subscribing.
  Unsubscribe keeps them for Resubscribe's check.
  [Delete Feed…](#deleting-a-feed) clears them only if the record is gone when the command finishes.
- How others observe it: the refresher's conditional requests, and FeedCenter.fetchState(of:).

## A refresh
<!-- id: refresh; keys: FeedRefresher, RSS, Atom, JSON Feed, Refresh All Feeds, App Transport Security, digest; src: TextMouth/Services/Feeds/FeedRefresher.swift, TextMouth/Feeds/FeedNetwork.swift, TextMouth/Feeds/FeedParser.swift, TextMouth/Feeds/FeedDates.swift, TextMouth/Services/Feeds/FeedReconciler.swift, TextMouth/Feeds/FeedDiscovery.swift, TextMouth/Feeds/JSONFeedParser.swift, TextMouth/Parsers/FeedJSON.swift, TextMouth/Resources/Info.plist, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Views/Feeds/FeedWording.swift, TextMouth/Models/FeedItem.swift, TextMouth/Feeds/FeedEnclosure.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift -->

- `FeedCenter.shared` owns `FeedRefresher`.
  `FeedNetwork` uses two ephemeral sessions, one for feeds and pages, one for downloads.
  Both send TextMouth's User-Agent, keep no cookies and cache nothing on disk.
  They are the app's only network connections, the podcast directory's too.
  App Transport Security allows arbitrary loads (Info.plist), since many feeds and episode hosts still use plain http; such a feed is flagged (Feed.usesInsecureTransport).
- Who may write it: FeedCenter: at launch when feedRefreshAtLaunch is on, every feedRefreshIntervalHours hours while TextMouth runs (never while that is 0; a turn in Low Power Mode is skipped; `ScheduleLoop`, shared with web reloads), and when the listener asks (refresh(_:) and refreshAll(origin:)).
  The refreshes TextMouth makes by itself never use an expensive or constrained network, and skip a feed the server called gone (FeedRefreshOrigin.isDiscretionary).
  At most four feeds refresh at once; one feed's never overlap.
  A feed the listener unsubscribed from is never refreshed (FeedRefresher.isChecked(_:)): refreshAll(origin:) passes over it, refresh(_:origin:) returns nil, and a fetch under way meanwhile changes nothing.
  Check Feed chosen from a menu drawn before says so (FeedWording.notChecked(title:)).
- How others observe it: a fetch sends the last ETag and Last-Modified date, and a 304, or a body whose digest matches the last, is unchanged, the feed's size kept as it was.
  FeedRefresher.fetchAndRead sends no validators and reads the feed whole when the last body [doesn't count](#this-macs-fetch-details), the number of entries kept has changed, or the record doesn't know its feed's size (Feed.entryTotal nil).
  FeedParser reads RSS 0.9x and 2.0, RSS 1.0, and Atom, with Apple's podcast elements and Podcasting 2.0's, up to 25 MB and 2,000 items, with XMLParser, and repairs one that isn't well-formed with [the portable XML tree](../platforms.md#the-portable-xml-tree) (FEED_PARSE_REPAIRED).
  An Atom entry's page is its alternate link, never its ID, and `xml:base` resolves Atom's relative addresses.
  A document whose first character is "{" is JSON Feed, 1.1 or 1.0, which JSONFeedParser reads, through FeedJSON, into the same ParsedFeed (format json); JSON that names no JSON Feed version is no feed.
  The readers share the rules for choosing an enclosure (FeedEnclosure.preferred(among:otherwise:)), an untitled item's stand-in title (ParsedItem.standInTitle(from:isHTML:)), and dropping content that only repeats the summary (ParsedItem.isRepeating(_:_:)).
  FeedDiscovery takes a page's application/feed+json alternate too, never plain application/json.
  Fetch, parsing and a first merge run off the main actor to prepare the texts.
  A second merge on the main actor takes the latest record.
  `FeedReconciler` gives new listings their [waiting dates](library-sync-devices.md#a-feed-item-on-two-devices) before either pass trims the list.
  A deleted item takes no slot and a played item keeps its date outside the window.
  Neither is announced as new.
  `ItemMatcher` finds an entry's item by its guid, today's or the first, else by its file's address; a guid that a listing leaves out is kept.
  At that address another title and date make another episode, except between two without a guid, and the one it replaces stays only if the listener holds it.
  A new item whose ID is taken gets a digest with its title and date, so no two episodes share a sync key.
  A feed that moved for good, by a permanent redirect or itunes:new-feed-url, is fetched from its new address from then on (FEED_MOVED).
  A move that arrives by sync ends the check under way, and its caller gets one of the new address (`addressChanged(of:)`).
  `FeedCenter` sends a `FeedRefreshReport` for each feed and a `FeedRefreshSummary` for a batch.
  `refreshEnded` asks for a sweep and a pass of the [newest-N rule](feeds-interface.md).
  Transfers and fetches wait on a FeedOnceContinuation (Feeds/FeedNetwork.swift), resumed by whichever comes first, the task's end or its cancel, since a CheckedContinuation resumed twice traps.
  One cancelled before it begins throws before any URLSession task exists, even offline.
  One cancelled between that check and the delegate is caught by URLSessionTask.resumeUnlessCancelled(otherwise:), so no cancel leaves FeedDownloadManager.run waiting for good.

## Downloads
<!-- id: downloads; keys: FeedDownloadManager, episode, enclosure, quit, Command-Q, partial download, queue; src: TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/Services/Feeds/FeedDownloadManager+PartialDownloads.swift, TextMouth/Feeds/FeedTransfer.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/Parsers/FeedTextConverter.swift, TextMouth/Models/FeedBookLink.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/Book.swift, TextMouth/Services/FileImportService.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Models/FeedItem.swift, TextMouth/Services/ImportStaging.swift, TextMouth/App/QuitFinisher.swift, TextMouth/Platform/macOS/Views/QuitNotice.swift -->

On a new download `FeedEpisodeImporter` keeps the separate names.
A kept download can gain the list on its return if the joined names still match its unedited credit exactly.
A comma in an older name never splits it.

- Owner: FeedDownloadManager, inside FeedCenter.shared, which downloads items one at a time:
  - in the order asked,
  - an item the listener opens, or a reader waits to go on to, coming first (download(_:of:origin:opening:startingNext:), which FeedCenter.download(_:of:startingNext:) calls for the reader's wait, opening nothing),
  - though never ahead of the download under way.
  An item asked for again while it waits keeps its place in the queue, unless the new ask opens it or starts it next, so a listener who asks at every Play does not send it to the back.

### Who may write downloads
<!-- id: downloads-writers; keys: cancelDownload, closeFeed; src: TextMouth/Services/Feeds/FeedDownloadManager.swift -->

- Who may write it: FeedCenter's download, open, and cancelDownload, and the newest-N rule (the List and download choice, below), whose discretionary downloads never use a network with data limits.
  A download records who asked for it as it finishes, or fails (FeedItem.downloadOrigin): the listener whenever the listener asked for it at any point, or made the item theirs meanwhile, otherwise the rule (FeedDownloadOrigin.after(_:given:), which never overwrites the listener's).
  A download stopped as its file arrives, by Cancel Download or the downloads section's Cancel, stops before its import (Task.checkCancellation() in downloadEpisode; feed review item 15), as an article stops before its book is written.
  Cancel Download makes its item the listener's, while the section's Cancel leaves each item whoever's it was (FR14).
  Each of those cancels, and the one Delete Feed… makes, sends FeedEvent.downloadCancelled(feedID:itemID:) once its item reads not downloaded (announceCancelled(_:)):
  - at once for a request taken out of the queue (FeedDownloadManager.cancel(_:of:), which cancelDownload calls, cancelEveryDownload(), closeFeed(_:)),
  - and for the download under way where its task ends (run(_:)),
  - never for the rule's put-off requests, a download stopped for quitting, or one that fails or finishes.
  The reader waiting for the next episode hears it (see [The reader](reader-navigation.md)).
  Delete Feed… closes the feed's downloads first (closeFeed(_:), closedFeedIDs):
  - the one under way stops,
  - those waiting to start and those put off go,
  - every resume data file of the feed goes with the partial file it names,
  - download(_:of:origin:opening:startingNext:) asks for none of its items,
  - commit(_:for:restoredKeptPackage:) discards the package of an import that ends meanwhile, and a restored kept package (FeedEpisodeImporter.restoresKeptPackage(_:)), through discardPackage(of:asTheListenersDeletion:because:) as Removal Behavior says,
  - closeFeed(_:) marks the items it drops not downloaded (markNotDownloaded(_:of:), shared with cancelEveryDownload() and withdrawRuleDownloads),
  - and the sweep of played downloads and the newest-N rule leave the feed alone, until reopenFeed(_:), once the feed is deleted or left as it was.
  FeedPartialDownloads (Services/Feeds/FeedDownloadManager+PartialDownloads.swift, FR14) removes resume data only together with the partial file it names, which the system keeps in the process's temporary folder.
  It reads every string of the resume data's property list, without decoding the system's undocumented layout, and removes only a plain file directly in that folder named as the system names a partial file, CFNetworkDownload_ and letters and digits then .tmp.
  Cancel Download, a transfer stopped for good, the launch's sweep of week-old resume data, the section's Cancel, and Delete Feed… all remove resume data through it.

### How downloads are observed
<!-- id: downloads-observers; keys: FeedEpisodeImporter, FeedQuitHold; src: TextMouth/Services/Feeds/FeedEpisodeImporter.swift -->

- How others observe it: an episode's file comes through a URLSessionDownloadTask, whose bytes go to the downloads' progress alone (the feed downloads' progress, below), never to its item's state or its record.
  A download that stops partway keeps its resume data in this Mac's Caches folder (Resume Data, a week).
  And the finished file waits in Feed Downloads until FeedEpisodeImporter imports it, as storage work, through the import pipeline (ImportStaging and FileImportService.publishReadableBook),
  - publishing the package in the feed's own folder, `Feeds/<feed ID>/` (destinationPackageURL),
  - and adding the book's row, with its feed link and no library folder, to the library on the main actor before that work ends (addFeedBook(_:); [Feed items](library-index-reading-feeds.md)).
  A download needs the feed's library folder all the same, which lists it: a feed whose folder is gone downloads nothing.
  An episode, audio or video, becomes an audiobook, a video one playing its sound, and an article an HTML book written from its text, or from its web page's article when its own text runs under 200 words and it links a page.
  The book's row and record name its feed and item (Book.feedLink and BookMetadata.feedLink, a FeedBookLink), which its feed's index holds and library.json never does.
  And every later save of the record keeps the link (Book.bookInfo(replacing:contentIndex:revisionFloor:)); writeVerifiedRecord checks it on read-back.
  Whatever an interrupted download left in Feed Downloads is swept away at the next launch.
  A rule download that a network with data limits refused waits (FeedItemState.waiting, FeedDownloadWait.network, with one FEED_DOWNLOAD_WAITING line) and is put off (putOff).
  The next refresh TextMouth makes by itself that wasn't skipped, which shows the network has no data limits now, asks for the downloads put off again (retryPutOffDownloads, from FeedCenter's refreshEnded).
  One that lacks room waits too (FeedDownloadWait.room), for the rule's next pass, which never removes anything to make room; a download the listener asked for still fails for want of room.
  As TextMouth quits, once the unsaved-changes guard lets it, the downloads are one piece of the quit's work (FeedQuitHold.work, kind "feed downloads"; see [Launch](../launch.md)), which ends when FeedDownloadManager.stopForQuit() ends or after three seconds (longestWait), whichever comes first:
  - stopForQuit stops every download (isStoppedForQuit),
  - lists each one asked for, the one under way first and those put off last, in this Mac's resume folder (Downloads at Quit.json, as SavedDownload, each with who asked for it),
  - and then stops the transfer under way, keeping its resume data when its server allows (FeedTransferHandle, through cancelByProducingResumeData).
  The next launch asks for them again (resumeDownloadsSavedAtQuit, after sweepLeftovers), only where the engine works on its own.
  - A quit the person asks for (0.4.4) is cancelled while the downloads keep their place, says so, and is asked again, instead of being left pending.
    - TextMouth says "TextMouth is finishing up before it quits: keeping the place of your feed downloads for next time.
      It quits when that is done." in a panel and through VoiceOver (QuitFinisher, QuitNotice).
    - A second Command-Q or the Dock's Quit during those three seconds is cancelled too and says the same words again, so it no longer quits at once with the list of downloads half written.
    - Only the system ending the session (log out, restart, shut down) is still answered .terminateLater by FeedQuitHold.hold, since cancelling it would stop the log out.
  - Downloads stopped for a quit that is then cancelled stay stopped (0.4.4).
    The work ends before the quit's last pass through the questions of step 0 and the unsaved-changes guard.
    So a Cancel there (a failed write during the wait, or a library move, a take, or an editor's edits that began meanwhile) leaves TextMouth open with isStoppedForQuit true for the rest of the session.
    Each download is listed for the next launch, which asks for it again.
    Nothing resumes them in the meantime, and FeedQuitHold's comment says so.

## Feed downloads' progress
<!-- id: feed-downloads-progress; keys: FeedDownloadProgress, progress bar, time left, Cancel Feed Downloads, VoiceOver progress, queue; src: TextMouth/ViewModels/FeedDownloadProgress.swift, TextMouth/Models/FeedDownloadProgressWording.swift, TextMouth/Models/TimeLeftEstimate.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/ViewModels/LibraryViewModel+FeedDownloadProgress.swift, TextMouth/Views/Feeds/FeedDownloadProgressSection.swift, TextMouth/Views/ContentView.swift, TextMouth/Models/FeedItem.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/App/MenuCommands.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/Feeds/FeedDownloadManager+PartialDownloads.swift, TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Views/Library/LibraryView.swift -->

The feed downloads' progress (FR10's feed half): what each Library window's feed downloads section shows, and what VoiceOver hears of a run of feed downloads.

- Owner: FeedDownloadManager.progress, a FeedDownloadProgress (ViewModels/FeedDownloadProgress.swift) on the main actor, whose state is a FeedDownloadProgressState: one run, from the moment the manager has work until it has none.
  It holds:
  - the downloads done and, of those, failed;
  - the download under way (its item's and its feed's titles, when it began, its file's BookDownloadProgress, nil for an article, whose page comes uncounted, and whether its book is being added to the library);
  - the sizes of the downloads waiting to start, as their feeds give them;
  - the newest-N rule's downloads waiting apart (FeedDownloadWaits: those put off for a network, FeedDownloadManager.putOff, and those waiting for room, which only their items' waiting states say), which outlast the run;
  - what the run's downloads took (WorkTiming, each timed from its start to its book in the library, a failure untimed);
  - when the run began;
  - and whether Cancel was pressed.

### Who may write the feed downloads' progress
<!-- id: progress-writers; keys: rulePauses, cancelEveryDownload; src: TextMouth/ViewModels/LibraryViewModel+FeedDownloadProgress.swift -->

- Who may write it: the manager, on the main actor.
  It tells the progress:
  - the queue after every change (publishQueue()),
  - each download's start (beginProgress(of:)),
  - every report of its bytes (receive(_:), through downloaded(_:of:estimate:for:), which changes the state without publishing),
  - its book being added (importAndCommit),
  - and how run(_:) ended (a FeedDownloadEnding: downloaded or failed, which are done, or waiting or stopped, which leave the run).
  A change that leaves nothing to run ends the run and forgets it, keeping the waits.
  Quitting clears it (stopForQuit(), through clear()), and it stays clear while the quit waits: publishQueue() and the end of the download under way tell it nothing once isStoppedForQuit (feed review item 21).
  Cancel is FeedCenter.cancelEveryDownload(), through LibraryViewModel.cancelFeedDownloads() (LibraryViewModel+FeedDownloadProgress.swift), a pause rather than a refusal (FR14).
  It calls FeedDownloadManager.cancelEveryDownload(), which:
  - cancels the task under way, unless its book is being added, which finishes;
  - empties the queue and the downloads put off;
  - sets every item it stopped back to not downloaded, the rule's waiting for room among them, which only their items' states say, in one change of each feed's record, each keeping who asked for it (FeedItem.downloadOrigin);
  - deletes every resume data file with the partial file it names (FeedPartialDownloads.discardAll(in:prefix:temporaryFolder:)) and, unless a book is being added, the files waiting in the holding folder;
  - tells the progress (cancel(), FEED_DOWNLOADS_CANCELLED);
  - and returns a Cancellation (stopped, finishing, and feedIDs).
  The center then pauses the newest-N rule for each of those feeds (rulePauses, a FeedRulePause: untilNextCheck, or untilTheCheckAfterTheOneUnderWay for a feed being checked as Cancel was pressed).
  So applyItemPolicy asks for none of its items until refreshEnded lifts the pause (endRulePause(afterCheckOf:)) at the end of a check of the feed that began after Cancel, the regular check, Check Feed, or Refresh All Feeds.
  Unsubscribe and Delete Feed… clear a feed's pause, a change of its List and download choice doesn't, and none outlives the process, so the next launch's pass covers every feed.
  The listener's own Download is never held back.
  The section's Cancel goes through LibraryWindowView.cancelFeedDownloads(of:in:), which:
  - moves VoiceOver's focus to the Library window's list once the section has gone, VoiceOverAnnouncer.afterSheetDelay later (focusListAfterCancel; feed review item 19),
  - and only once those focus attempts have been posted announces what Cancel did (FeedDownloadProgressWording.cancelled(stopped:finishing:comingBack:), REV13 item 3).
  cancelTargets and Cancellation.Stopped (feed, item, title) back cancelEveryDownload() and downloadsCancelWouldStop.
  FeedCenter.comingBack(of:) counts as a FeedCancelReturn those the rule downloads again by itself (ruleWouldDownload(_:) among countedItemIDs(in:under:)).
  So FeedDownloadProgressWording.comingBack(_:) says only what will happen, in cancelled(stopped:finishing:comingBack:) and cancelButtonHint(_:).
  FeedCenter.cancelButtonHint() feeds FeedDownloadProgressSection's hint.
  A download that begins after Cancel, as one the listener asks for while the one Cancel let finish is being added, ends the cancelling (FeedDownloadProgressState.begin(_:); feed review item 13).
  Before it writes its book, downloadArticle checks for cancellation, so an article stopped while its page was fetched is not written from its summary, by Cancel Download either.

### How the feed downloads' progress is observed
<!-- id: progress-observers; keys: FeedDownloadProgressObserver, TimeLeftEstimate; src: TextMouth/Views/Feeds/FeedDownloadProgressSection.swift -->

- How others observe it: only FeedDownloadProgressObserver (Views/Feeds/FeedDownloadProgressSection.swift) observes it, through a ProgressObserver (Views/ContentView.swift), as the import and text overlays observe theirs.
  And LibraryWindowView (Views/ContentView.swift) attaches it below LibraryView with safeAreaInset, so it insets the list rather than covering it.
  It draws FeedDownloadProgressSection only while downloads run, inside a TimelineView that shows it anew every 5 seconds from the run's start (FeedDownloadProgressWording.refreshInterval), which brings the bytes the state keeps without publishing.
  So a download's bytes never compare a feed's record (#1410) or redraw a list or a feed row (PERF12), and FeedItemState.downloading carries no progress: an item's row says "Downloading" without a percent, and a kept place beside it is spoken as "42 percent read" (FeedKeptProgress).
  The section is a container labelled with all its lines (spokenStatus(at:)), holding its heading, its bar (overallBarLabel), its lines, and Cancel (cancelButtonLabel, "Cancel Feed Downloads", and cancelButtonHint), dimmed once pressed.
  TimeLeftEstimate (Models/TimeLeftEstimate.swift) gives the time left once one download has reached the library (secondsLeft(at:)), and none once Cancel is pressed.
  A run the newest-N rule began, which nobody heard begin, is announced once as it has lasted ImportProgress.announcedAfter, at medium priority, with the downloads under way and the time left (FeedDownloadProgressWording.underWay(_:secondsLeft:)).
  The announcement comes from announceStartIfDue(at:), for a run whose first download began byItself, unless a quarter was heard or Cancel pressed first (feed review item 17).
  A run that has lasted ImportProgress.announcedAfter, 10 seconds, announces each quarter of its downloads once, at medium priority, and its end, naming the download of a run of one, unless Cancel was pressed or nothing downloaded, failed, or waits.
  What Cancel stopped is said by the window it was pressed in, once its focus has moved (above):
  - the downloads stopped,
  - the download that finishes all the same,
  - and when TextMouth downloads again by itself (FeedDownloadProgressWording.retryAfterCancel), which the Cancel button's hint says too.
  ShortcutAction.speakDownloadProgress, under Information with no default key, working in every window but an audio editor's, and Library > Speak Download Progress post speakDownloadProgress, which the library model hears (observeDownloadProgressRequests()).
  The library model answers with FeedDownloadManager.spokenProgress(), which counts the waits anew first, since a wait for room lives only in its item's state.

## Played downloads and their deletion
<!-- id: played-downloads-their-deletion; keys: playedDate, downloadDeletedDate, Delete Download, delete after, bookDidFinish, Trash; src: TextMouth/ViewModels/OggConversionProgress.swift, TextMouth/Services/Feeds/FeedLifecycle.swift, TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Services/ReadingStatsService.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouthProductionTests/FeedItemRecordTests.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Models/FeedBookUse.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/Services/Feeds/FeedReconciler.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/ViewModels/TranscribedBooks.swift, TextMouth/Phone/PhoneSession.swift -->

- Owner: each item's playedDate, downloadedDate, and downloadDeletedDate, in its feed's record.
- Who may write it: ReadingStatsService.markBookFinished posts bookDidFinish, and FeedCenter marks the item whose download finished played (FEED_ITEM_PLAYED), so a finished episode or article counts among Books Finished too.
  The listener sets or clears it with markPlayed(_:of:) and markUnplayed(_:of:), and markAllPlayed(of:) sets it for every unplayed item of a feed, in one change of its record.
  A sweep (requestSweep()) runs at launch, after each refresh, when an item plays to its end or is marked played, and whenever the books open in readers change.
  It deletes the file of each download played at least feedDeleteDownloadsDaysAfterPlayed days ago, or the feed's own number (0 at once, -1 never), for good, with dataless files left in the cloud.
  One the listener asked for after the item had played (downloadedDate) isn't due until it plays anew (B215).
  Nor is one still to be heard here (`hasUnheardDownload`) when another device played the item, before the download arrived or after: `dateUnheardDownload(at:)` dates it behind that mark, whose clock can be ahead (FR56).
  It keeps the package, with an article's content.md in it (FeedItemPackage.staysWithoutTheFile(_:)), while it holds the listener's state, in the order the feed items entry gives ([Feed items](library-index-reading-feeds.md)).
  It deletes under these limits:
  - A book in `FeedLibraryHost.feedBooksInUse` waits for the next pass.
    This covers open readers, exports, transcription, Edit Text and audio conversion, from the queue through cleanup (`OggConversionProgress.pendingBookIDs`).
    It covers a transcript being changed too: Clean Up, its Undo, and Delete (`TranscriptStore.rewriting`), and Attach Transcript (`TranscriptAttachments.bookIDs`, B293).
    After a day the iPhone can close a finished reader behind the Library (`closeFinishedReader`, B206), only if nothing remains to hear and no other work holds the book.
    Both rules check again after reading cloud state, each download against the rule too (`confirming`), and report busy books in `inUseBookIDs`.
  - never while the library's index is being recovered, never a download made before FR11 that has not moved into its feed's folder,
  - and, in a library in the cloud, only a package this Mac holds whole, as the packages' cloud states, read off the main thread first, say (packagesHeldWhole, FEED_SWEEP_LEFT_IN_CLOUD).
  The removal goes through removeDue(_:from:by:at:putOffEvent:confirming:), which the [newest-N rule](feeds-interface.md) shares:
  - the records and the feeds' indexes are written and waited for on the main actor (LibraryViewModel.readyFeedFilesForRemoval(of:keepingPackages:)),
  - the files are removed off the main thread, on the download manager's import queue (FeedDownloadManager.runBesideImports(_:)), inside StorageBoundary.perform as StorageWork.removingFeedDownloads,
  - so a data-directory move and a removal wait for each other (a removal held logs FEED_DOWNLOAD_DELETE_WAITING),
  - reading TextMouthPaths.root only after any wait, as the move left it,
  - and the outcome is settled on the main actor (settleFeedFileRemovals(_:failures:)).
  No removal races a download into a kept package: it is asked for only once the item's row is on the feed's shelf, and its import then waits on that queue behind the removal.
  Each removal writes FEED_DOWNLOAD_DELETED, saying whether the package was kept and which rule removed it.
  A failed index write puts the sweep off (FEED_SWEEP_PUT_OFF), and the newest-N rule's removals (FEED_RULE_PUT_OFF), whose passes log what they asked for (FEED_RULE_DOWNLOADS) and the downloads they left in the cloud (FEED_RULE_LEFT_IN_CLOUD).
  An item whose book the library no longer lists is noted not downloaded (FEED_DOWNLOAD_FORGOTTEN), as is one In Library whose book has left the library (FEED_LIBRARY_BOOK_GONE).
  A rule's removal notes its item not downloaded only while the item still names the book it removed (FeedCenter.noteDownloadGone(_:of:at:byListener:removing:)), so one asked for again meanwhile shows its transfer.
  A book In Library is the library's own, which no rule of its feed removes.

### The listener's deletions
<!-- id: listener-deletions; keys: deleteDownload, Delete Episode, syncedAt; src: TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedLifecycle.swift, TextMouth/Services/Feeds/FeedCenter+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

- Delete Download and the library's Remove follow the [same file order](library-index-reading-feeds.md#removing-and-restoring-a-feed-items-file) on the main actor.
  Delete Episode removes the whole package under this device's Trash setting.
  A local request stops conversion and closes an open reader.
  A transcription or export refuses it immediately (`FeedDownloadInUseError`, `FEED_DOWNLOAD_DELETE_REFUSED`), as for Delete Feed….
- `deleteItem(_:of:syncedAt:)` with a date from sync checks the record against the download and kept rows.
  The next sync retries an incomplete index, an active download, an open reader or a package in use.
  A postponed download can be cancelled.
  A book moved into the library stays.
- The deleted item stays hidden in the record while listed and for 90 days from deletion once unlisted (`FeedReconciler.deletedItemRetention`).
  A refresh listing none of the known items forgets no deletion.
  The synced deletion outlasts the local record.
  FeedDownloadManager.cancel(_:of:) returns whether the download stopped or finishes, .finishing for the one whose book is already being added (isAddingToLibrary), and FeedCenter.cancelDownload(_:of:) makes the item the listener's only when it stopped.
  Only while its task is not cancelled does download(_:of:origin:opening:startingNext:) merge a new ask into the download under way; otherwise it queues a fresh request, which run's catch leaves alone.
