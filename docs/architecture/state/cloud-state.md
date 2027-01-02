# Cloud state
<!-- id: cloud-state; keys: iCloud Drive, Google Drive, Dropbox, File Provider, offline library, sync; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

research/CLOUD-STORAGE-RESEARCH-2026-10-03.md and research/CLOUD-STORAGE-PLAN-2026-10-03.md, at the repository's root, explain the design, and research/CLOUD-STORAGE-MANUAL-TESTS-2026-10-03.md says what real drives have verified and what remains to check by hand.

## Library location and each book's cloud state
<!-- id: library-location-each-book-cloud; keys: CloudServices, iCloud Drive, Google Drive, Dropbox, dataless, ubiquitous item, evict download, BookCloudStates; src: TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/UbiquitousItemStatusProvider.swift, TextMouth/Services/BookCloudStorageService.swift, TextMouth/Services/PublishedFileProgress.swift, TextMouth/Feeds/NetworkReachability.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Views/Library/BookCloudNote.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift, TextMouth/Services/ReaderWorkingCopy.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouthProductionTests/CloudTestDoubles.swift -->

Where the library lives, and each book's cloud state.

- Owner: nothing stores either.
  Both are read fresh from file-system metadata, with downloading switched off, by the two services CloudServices holds.
  The contract (Models/CloudStorageContract.swift) defines what they answer with (StorageLocation, CloudItemStatus, BookPackage, BookDownloadProgress, BookCloudState, and BookCloudError) and the words each state and failure is shown and spoken in.
  Until TextMouthApp installs the services, LocalItemStatusProvider and LocalBookStorage treat every library as local.
The iPhone never installs them, so code that must judge a folder on both asks `SyncCenterEnvironment.liveLocate` (B40).
Tests install fakes (TextMouthProductionTests/CloudTestDoubles.swift) and put the previous services back.
  - UbiquitousItemStatusProvider reads single items, files and folders: Foundation's ubiquitous-item keys and the file system's dataless flag, which overrules a key that disagrees.
    It also reports, from the same read, whether the item carries sync flags of its own (SyncFlagReporting.flaggedStatus(of:), a FlaggedItemStatus).
    It tells where a folder lives from its path (iCloud Drive's Mobile Documents, or a File Provider drive in CloudStorage, named for its service), from iCloud Drive managing it elsewhere, as it does Desktop and Documents, or from its volume.
    And it asks the sync service to download a file or remove its local copy (FileManager's startDownloadingUbiquitousItem and evictUbiquitousItem).
  - BookCloudStorageService reads whole books: each look at a package lists it and reads the state of each file and of the package folder itself (a Survey), and decides once which items the sync service syncs (Survey.packageItem).
    The package is the one item when it carries sync flags and none of its listed files does, as on iCloud Drive, whose files inside a package carry none and are refused, as items that don't exist, when a download or a removal is asked for one of them.
    Otherwise each file is, as on Google Drive and Dropbox, whose files carry flags of their own (as their package folders do too).
    For a package synced as one item, the book's state comes from the package's flags, Downloading while the sync service fetches it whole.
    The refusal of a book with changes not uploaded reads the package's upload flag.
    A download asks for the package and ends on its download error.
    And a removal evicts it.
    Nothing inside such a package can be looked up while it is evicted without downloading the whole package, so every check of a file inside a package runs with downloading off, as the reader's and Book Settings' do (LocalBookFiles.availability(of:isDataless:)).
    Book Settings looks at the package first and then the file (LibraryBookInfoReader).
  - It downloads by asking the sync service for every missing item and checking every half second until all are here.
    It fails at once while this Mac is offline (NetworkReachability), when an item reports a download error, or when the package disappears, and after a minute in which nothing arrives or downloads.
    Meanwhile it listens, through PublishedFileProgress (Progress.addSubscriber), for the progress the sync service publishes for the package as a whole, as iCloud Drive publishes it for a package it syncs whole, and for each file still to come, as Google Drive and Dropbox publish it.
    The listener hands on only a download of the item it listens to (isDownload(_:of:)): an upload, or the progress the system also hands a folder's listener for each item inside the folder, is not.
    It tells this from the operation and the URL the published progress carries in its user info, since the proxy's own properties can still read nil then.
    The parts it hears fold into BookDownloadProgress (completedBytes by size, partialFiles by files), in whole percent per file, never going back, forgotten once the file is here, and a growing part keeps a stall away.
  - It removes downloads, refusing while changes wait to upload, and reporting a removal the sync service refuses as BookCloudError.removalFailed.
- Who may write it: BookCloudStates.shared, on the main actor, records what the library list and the readers learn: where the library lives, and each book's latest state, a download's progress included.
  LibraryCloudRefresher.shared refreshes it while a Library window is visible: when one appears, when the app becomes active, when a book is added, moved, or removed, and on the cadence LibraryCloudRefreshCadence gives, every minute, or every 2 seconds while any book downloads.
  Those 2-second refreshes read only the books recorded as downloading, and every thirtieth reads every book, so the rest of the list is still read once a minute (LibraryCloudRefreshScope); every refresh an event asks for reads every book.
  Refreshes never overlap, and each reads off the main thread: where the library lives, once (libraryLocation(), then state(of:in:) for each package), stopping there for a library outside a cloud location.
  BookCloudStates.refresh records the results in one assignment, publishing nothing when nothing changed.
  A download TextMouth runs is bracketed by beginDownload and endDownload, and refreshes leave that book's state to it meanwhile.
  In a process hosting tests the shared refresher never refreshes.
- How others observe it: every Library window observes BookCloudStates.shared.
  Only in a cloud location do its rows show and speak each book's note (BookCloudNote) and does TimeRemainingBar count the books in the cloud; elsewhere the list is as it was.

## The list's cloud commands
<!-- id: list-cloud-commands; keys: LibraryCloudCommands, LibraryCloudCommand, LibraryCloudRefusal, DownloadOrigin, context menu, Library menu; src: TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/VoiceOverAnnouncer.swift -->

The list's cloud commands.

- Owner: LibraryCloudCommands.shared, which runs Download Now, Remove Download, Keep on This Mac, Stop Keeping on This Mac, and Show in Finder.
  LibraryCloudCommand.commands(for:isSelection:states:kept:) decides which a book or a selection offers, from the recorded states and the books kept on this Mac.
- Who may write it: a book row's context menu, and its VoiceOver actions, which offer the same commands under the same names, and the Library menu, for the two keep commands (books kept on this Mac, below).
  Downloads start in three ways, each downloading its books one at a time and recording each one's progress and how it ended: Download Now; Keep on This Mac, for the books it keeps that are in the cloud; and the refresh that finds kept books only in the cloud.
  Each says and logs what its DownloadOrigin calls for.
  Remove Download refuses a book open in a reader or kept on this Mac without asking the storage (BookCloudError.bookIsOpen and .keptOnThisMac), the storage refuses one with changes not uploaded, and a second request for a book under way does nothing.
  On the iPhone (`closesReaders`) a book open when the command is given has its reader closed instead, by the last look before its files go (`finalCheck`, B192), so a book that stays plays on.
  The storage also refuses unless the sync service proves the cloud's copy (BookCloudError.cloudCopyNotProven(CloudCopyDoubt), from CloudItemStatus.cloudCopyDoubt, read for each downloaded file the removal would remove):
  - an upload state not given counts as not uploaded (.uploadNotReported);
  - then an upload error (.uploadFailed) and a conflict (.inConflict);
  - a downloading status other than current that the drive reported (.notCurrent);
  - and no downloading status at all (.currentNotReported).
  BookCloudWording.removalRefusal words each; only .currentNotReported is lasting, and it names the current drive's own online-only command (onlineOnlyCommand(of:)) after Show in Finder, never a deletion.
- How others observe it: BookCloudStates.shared shows each download in every window.
  VoiceOverAnnouncer announces each command's start and, when every download was removed, one summary from the window that asked.
  A removal that kept any download is shown in an alert alone (LibraryCloudRefusal), whose message is the whole summary of what was removed, what stayed, and why, with nothing announced besides (REV14's alert-only rule, #2094).
  Keep on This Mac's one announcement covers the start of the downloads it begins, and a refresh's downloads of kept books announce nothing but that notice for the reading list's books.
  LibraryCloudWording words every title and announcement.
  Book Settings reads a book's metadata off the main thread through LibraryBookInfoReader and never downloads: a book only in the cloud shows the metadata the library keeps, and writing such an EPUB's file is refused.
- With library sync on, Keep on All Devices and Stop Keeping on All Devices stand in the two Keep on This Mac commands, and a placeholder offers Download Now ([Library sync: what each device holds](library-sync-devices.md#keep-on-all-devices-and-the-downloads-after-a-sync)).

## Books kept on this Mac
<!-- id: books-kept-this-mac; keys: KeptBooks, keep downloaded, pin offline, KEEP_ON_MAC, Kept Books.json; src: TextMouth/Services/KeptBooks.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Views/Library/BookCloudNote.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/App/MenuCommands.swift -->

Books kept on this Mac (Keep on This Mac).

- Owner: KeptBooks.shared, on the main actor: the IDs of the books this Mac keeps downloaded, a choice of this Mac's alone, as Finder's Keep Downloaded is.
  It is saved atomically in this Mac's own folder (MachineLocalPaths.keptBooks, Kept Books.json), never in library.json or a package record, which every Mac reads.
  A file that can't be read or decoded is preserved beside itself (SavedFile) and keeps no book.
  A book that leaves the library leaves its ID behind, unread, so a package taken back into the library keeps the choice made for it.
- Who may write it: LibraryCloudCommands.keep(_:in:from:) and stopKeeping(_:from:), from a row's context menu and its VoiceOver actions (LibraryCloudCommand.Kind.keepOnThisMac and .stopKeepingOnThisMac).
  They also run from the Library menu's Keep on This Mac and Stop Keeping on This Mac, which post keepOnThisMac and stopKeepingOnThisMac.
  The Library window that takes the command (LibraryCloudWindowSupport, through LibraryView's takesCommand(_:)) runs it on its selection with setKeptFromMenu(_:for:in:from:), and when no row of the selection would offer it, VoiceOver hears why nothing changed (LibraryCloudWording.keepMenuRefusal).
  Keeping a book that is in the cloud, or whose download failed, downloads it at once, as Download Now does, under one announcement for both (keepStarted); stopping downloads and removes nothing.
- How others observe it: Library windows observe it.
  LibraryCloudCommand.commands(for:isSelection:states:kept:) offers Keep on This Mac for the books not kept and Stop Keeping on This Mac for the kept ones, only in a cloud location and whatever each book's state, so a book waiting for sync can be kept before it arrives.
  Rows show and speak "Kept on this Mac" after the cloud note (BookKeptNote, BookCloudStates.listsAsKept), and TimeRemainingBar counts the kept books (countKept).
  After each refresh, LibraryCloudRefresher hands the library to LibraryCloudCommands.downloadEvictedKeptBooks(in:), which downloads every kept book the refresh recorded as only in the cloud, announcing nothing.
  One whose download failed waits keptBookRetryDelay, five minutes, before a refresh tries it again.
  Remove Download refuses a kept book (BookCloudError.keptOnThisMac).
  The log has KEEP_ON_MAC lines for keeping and stopping, and KEPT_BOOK_DOWNLOAD lines for the downloads.
- With library sync on, KeptBooks also holds the books kept on all devices (syncedBookIDs), derived from the sync's registers and never saved here, and isKept(_:) answers for them ([Library sync: what each device holds](library-sync-devices.md#keep-on-all-devices-and-the-downloads-after-a-sync)).

## Books the reading list keeps
<!-- id: books-reading-list-keeps; keys: KeptBooks, downloadWhatFits, free space reserve, keepsReadingListBooks, reading list keep, DOWNLOAD_SKIPPED_NO_ROOM; src: TextMouth/Services/KeptBooks.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Views/Library/ReadingListOptionsBar.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/Models/LibraryInfoWording.swift -->

- The reading list's books are kept for a second reason, derived and never stored: KeptBooks holds readingListBookIDs, which LibraryViewModel.observeReadingListKeeping() hands it one turn of the main queue after each change of the list (never saved).
  It also holds keepsReadingListBooks, this Mac's own choice, on until cleared, saved apart in MachineLocalPaths.keepReadingListBooks (Keep Reading List Books.json) and shown as the checkbox "Keep these books on this Mac" in ReadingListOptionsBar only while BookCloudStates.showsCloudNotes.
  Its contains(_:) and bookIDs answer for the listener's own choice (they decide Stop Keeping, which is offered only for those, and the file).
  Its isKept(_:), keepsAnyBook, and count(of:) answer for either reason, and are what the rows, the summary, downloadEvictedKeptBooks(in:), its retry wait, and Remove Download read.
  Its isKeptForReadingList(_:) and isKeptOnlyForReadingList(_:) answer for the list alone (the first whether or not the listener also kept the book, the second only when they did not).
  Remove Download's refusal is BookCloudError.keptOnThisMac for the listener's own keep, .keptForReadingList for a book the list alone keeps, and .keptOnThisMacAndForReadingList for a book kept for both.
  The last refusal's words name both reasons and give the advice in order (`BookCloudError.stopKeepingFirst`, then `LibraryCloudWording.thenLetGoOfOneBook`).
  Stop Keeping on a book the list also keeps says so (LibraryCloudWording.stoppedKeeping(titles:stillKept:)), and the Library menu's Stop Keeping on a book the list alone keeps says it is kept for the reading list and how to let it go (keepMenuRefusal(...keptOnlyForReadingList:)).
  The observation also calls downloadEvictedKeptBooks(in:) for books that arrive on the list through a sync; Add to Reading List from a window downloads the books it added at once (LibraryCloudCommands.downloadBooksAddedToReadingList).
  Every download that nobody asked for just then, and Add to Reading List's, starts only the books that fit.
  LibraryCloudCommands.downloadWhatFits(of:in:from:origin:) reads each book's remaining size (BookCloudStorage.bytesToDownload(of:), from the sizes its files report, nil when unknown, which then takes nothing).
  It reads the volume's free space too (ArchiveLimits.volumeFreeSpace(at:), less ArchiveLimits.standard.freeSpaceReserve, 1 GB), all off the main thread, and the books left over wait for a later refresh.
  LibraryCloudCommands.planDownloads(of:) starts only the first book of unknown size in a pass and puts the books after it off (deferred), since the room cannot be weighed until it has downloaded.
  LibraryCloudCommands.downloadWhatFits loops: it downloads what starts, waits for it, then plans the deferred books again against the free space read afresh.
  Plans take turns, and adding sizes stops at the first unknown one.
  Each pass after the first first drops the books isStillWanted no longer wants, since they waited through a whole download.
  A book stays wanted: Download Now's books always, a keep's and a refresh's while the book is kept for either reason, and the reading list's add while the book is on the list and keepsReadingListBooks holds.
  The loop ends when nothing is deferred or the task is cancelled.
  A later pass that leaves list books out for room says so once (announceShortfallOfLaterPass, in the first notice's words for a list none of whose books starts).
  And every book left out for room, kept by the listener or by the list, is logged once as DOWNLOAD_SKIPPED_NO_ROOM until it next starts (noteShortOfRoom).
  One huge book of unknown size can still fill the disk once it has started.
  VoiceOver hears one notice, at medium priority, the first time the list's books start or find no room (LibraryCloudWording.readingListDownloadsStarted(titles:short:quietly:)), once for each book, so a book evicted again or still short of room says nothing more.
  Turning the checkbox on says it afresh.
  Book Settings says "for the reading list" (BookInfoFacts.isKeptOnlyForReadingList).
  Nothing is removed by a book's leaving the list.
- With library sync on, the checkbox shows in a library that is not in a cloud folder too, and the downloads run after each sync, on Wi-Fi or Ethernet only ([Library sync: what each device holds](library-sync-devices.md#keep-on-all-devices-and-the-downloads-after-a-sync)).
## Maintenance in a cloud library
<!-- id: maintenance-cloud-library; keys: dataless files, startup repair, metadata refresh, text cache batch, CloudSkips, MaintainedFiles, fileInCloud; src: TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/TextCacheUpdateQueue.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Parsers/TextCacheFingerprint.swift, TextMouth/Services/SyncPlaceholder.swift -->

Maintenance in a cloud library.

- Owner: MaintenanceFileAccess, through which the startup repair, the metadata refresh, the text cache batch, Redo Text Extraction, and the statistics pass ask whether a book's files are in the cloud, and read them: live in the app, and a fake in hosted tests, which cannot make real dataless files.
  Extraction of a MOBI book waits for its matching .apnx file if that file is only in the cloud.
- Who may write it: each pass checks, before it reads a book, that none of the files it will read is in the cloud (fileInCloud(of:reading:), with the MaintainedFiles it reads), and reads with dataless files left in the cloud.
  It checks again before it saves, so nothing read from a file that went to the cloud meanwhile is committed, and a file that goes to the cloud while it's read counts as skipped.
  presence(of:) answers present, absent, or in the cloud, and only an absent file counts as missing.
  In a synced library Remove Download leaves nothing in a file's place, so fileInCloud(of:reading:) also names a file that the sync has still to fetch (`SyncPlaceholder.missingContent(at:contentFile:)`).
  Each pass counts the books it left in its CloudSkips.
- How others observe it: a pass that skipped any book writes one MAINTENANCE_SKIPPED_IN_CLOUD line, and Redo Text Extraction also says how many in Storage settings' status line (`textReextractionOutcome(skippedInCloud:heldByEdits:unread:)`).
  The statistics pass counts a book there only when its row or its saved index shows that there is work to do.
  A skipped book is caught up the next time its files are on this Mac, and a reader that downloads a book rebuilds its outdated cache as it loads.
