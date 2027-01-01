# Feeds on the iPhone: rows, the hub, and focus
<!-- id: phone-feeds; keys: FR53, F1, F4, iPhone feeds, PhoneFeedsHub, PhoneFeedRows, PhoneFeedPresentations; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Platform/iOS/App/PhoneFeedPresentations.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).
The iPhone runs the Mac's feed engine ([Feeds](state/feeds.md)) and the Mac's models, commands, and words.
FR53's phase F1 adds the iPhone's screens over them, F2 the refresh in the background and the Feeds settings, and F3 the downloads that go on while the app is suspended.
Phase F4 adds OPML, Feed Settings' settings, Refresh All Feeds Now, and Move to Library….
What a person reads is in [Feeds on the iPhone](../user/feeds-on-iphone.md), and the tests in [Testing the iPhone app](../developer/testing-iphone.md).

## Rows, and what the phone offers
<!-- id: phone-feed-rows; keys: PhoneFeedRows, feedRow, itemRow, offers, FeedAction, FeedItemAction, Feeds section, PhoneLibraryOffer; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Phone/PhoneLibraryChoices.swift, TextMouth/Phone/PhoneRowValue.swift, TextMouth/Views/Feeds/FeedLibraryPresentation.swift, TextMouthiOSTests/PhoneFeedsHubTests.swift -->

`PhoneFeedRows` is plain code that compiles on both apps and chooses which of the Mac's commands the phone offers, putting the Mac's content in the Library's row value (`PhoneRowValue`).
- A feed's row (`feedRow`) has the Mac's label and title, its counts and last check as the detail, and the Mac's `FeedAction`s as `PhoneLibraryOffer.Command`s (`.feed(FeedCommand)`).
- An item that is not downloaded has a row of its own (`itemRow`, `.feedItem(FeedItemCommand)`); a downloaded one is a book row that offers the item's commands beside the book's own and in place of the book's removal, since Delete Download is that (`bookRowActions`).
  In an open folder, the row's label and detail take the [waiting place and bookmarks](state/feeds-interface.md#interface-how-others-observe-it) in place, keeping the row ID.
  A place arriving starts no download.
- `offers(_:)` leaves out Show in Finder alone, which is the Mac's.
- `gather` collects what one Library screen holds of feeds: the Feeds section's rows, the folders (a feed's own folder is not also listed as a folder), and the feed counts a folder's row says.
  In a feed's folder it gathers the items, newest first, and the summary (`summary(of:books:wordsPerMinute:livePositions:)`).
- In a title search, `search` narrows every feed's listing as its folder does, and leaves out the items whose books All Items already found.
- The list's signature holds the IDs of its folders and feeds, since sync can put another one in place of one with the same name and counts.
- When only some books changed, their rows alone are built anew, and `actionsByBook` reads the feeds' entries once for all of them.
- `feedAction` and `itemAction` build a command from the engine's record when it runs, not as the row was drawn, so a menu drawn before a download ended still acts on the item as it is, and nothing runs for a feed or item that has gone.
- `PhoneLibraryChoices.views` offers Feeds in the Library view sheet, and any view that lists feeds, once a feed exists.

## The hub and the presentations
<!-- id: phone-feeds-hub; keys: PhoneFeedsHub, PhoneFeedPresentations, FeedCommandRunner, Add Feed sheet, requestAddFeed, FeedCommandContext, presenter; src: TextMouth/Phone/PhoneAppModel.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Platform/iOS/App/PhoneFeedPresentations.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedItemDescriptionSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift, TextMouth/Views/Feeds/FeedCommandRunner.swift -->

The Mac gives each Library window a `LibraryFeedsPresenter`; the phone has one window, so `PhoneFeedsHub.shared` holds one presenter for every Library screen stacked in it.
- The root shows the presenter's sheets and alerts (`PhoneFeedPresentations`, a modifier for each so the type checker takes the chain):
  - Add Feed, Feed Settings, an item's description, and Move to Library…;
  - the question asked before a command that can't be undone, and the notice after one.
  A Library row only hands its command to the hub, which runs it through the Mac's `FeedCommandRunner` with a `FeedCommandContext` that has no window.
- Add Feed… closes the Add to Library sheet first and opens its own once that has closed (`requestAddFeed(parentPath:)`, `showRequestedAddFeed(in:)`), since a sheet opened while another closes is refused.
  The feed's folder goes in the folder the Library showed when that can hold one, else at the top (`AddFeedPlaces.initialParent`).
  Add Feed remembers the screen before dismissal starts (`PhoneAppModel.screenConfirmations`).
  Leaving that screen retires the subscription confirmation, even on a quick return.
  The warning about an unencrypted feed still appears.
- The presenter's announcements go to `PhoneAnnouncer`, queued after VoiceOver's own speech.
- Feed Settings' Unsubscribe and Delete Feed… each ask in an alert of the sheet's own, and the runner says what was done once it has closed.

## OPML, Refresh All Feeds Now, and Feed Settings' settings
<!-- id: phone-feeds-commands-f4; keys: PhoneFeedCommandRows, OPMLFileRequest, OPMLExport, opmlFileChosen, opmlExportEnded, fileImporter, fileExporter, PhoneFeedInfo; src: TextMouth/Platform/iOS/Views/Library/PhoneFolderSettingsSheet.swift, TextMouth/Views/Feeds/OPMLImportSheet.swift, TextMouth/Views/Feeds/LibraryFeedsWindowSupport.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedCommandRows.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneOPMLImportSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Phone/PhoneFeedInfo.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingRows.swift, TextMouthProductionTests/PhoneFeedCommandsTests.swift -->

- Import OPML… and Export OPML… are one seam on both apps: `LibraryFeedsPresenter.chooseOPMLFile(in:parentPath:)` and `chooseOPMLDestination(in:)`.
  The Mac's half opens an `NSOpenPanel` or `NSSavePanel`; the iPhone's keeps what it asks for in the presenter (`opmlFileRequest`, `opmlExportRequest`), since a file importer or exporter must be shown by a view.
  What follows is shared: `opmlFileChosen` and `readOPMLFile` (inside the file's security scope, which a file from another app's folder needs), `canExportOPML`, `OPMLExport.of(_:)`, and `opmlExportEnded`.
  A picker closed with nothing chosen (`Error.isUserCancellation`) says nothing.
  Leaving Settings ends the iPhone's OPML export confirmation, including any retry.
  A failure or a report of feeds left out still reaches the listener.
- `PhoneFeedCommandRows` ends Settings' Feeds section with Refresh All Feeds Now, Import OPML…, and Export OPML….
  Each picker, and the Import sheet (`PhoneOPMLImportSheet`, over `OPMLImportModel`), hangs on a row of its own, since two file pickers on one view are reported not to work.
  What a picker's file leads to waits `VoiceOverAnnouncer.afterSheetCloses`, since a sheet or an alert asked for while the picker is still closing is refused.
- `PhoneFeedsHub.refreshAll(in:)` runs the Mac's Refresh All Feeds through the presenter, whose two announcements go to `PhoneAnnouncer`.
  `PhoneFeedAnnouncements.words` leaves `.refreshedAll` to the presenter and automatic arrivals to the hub.
- Feed Settings' settings are `PhoneFeedInfoSheet` over the Mac's `FeedInfoModel`, with the rows Settings uses (`PhoneSwitchRow`, `PhoneStepperRow`, `PhoneThresholdRows`) and `PhoneFeedInfo` for the switches' words.
  `PhoneListeningOptions` is shared with Folder Settings and follows changes to the global choice.
  It preserves the Mac window choice and retains the advance download switch while dimmed.
- Move to Library… is `PhoneFolderSheetTask.moveToLibrary` over the Mac's `MoveToLibraryRequest`, in the folder sheet Move to Folder... uses, which the root presents from `LibraryFeedsPresenter.moveToLibrary`.
  `readerMoveClosings` returns focus to Book Actions after a reader move.
  `PhoneFeedFocusRequest.returning` keeps the episode row as a possible successor for Back.

### Making a folder in a feed picker
<!-- id: phone-feed-folder-choice; keys: New Folder, Add Feed, Import Subscriptions, Feed Settings, OPML; src: TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneOPMLImportSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Phone/PhoneFolderSheetModel.swift, TextMouth/Views/Feeds/AddFeedSheet.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouthProductionTests/PhoneFeedInfoTests.swift -->

`PhoneFeedFolderChoices` opens New Folder over the list so Cancel keeps the old selection.
Add Feed and Import Subscriptions use `AddFeedPlaces.newFolderParents` to leave room for the subscription's own folder.
Feed Settings can use the new folder directly and calls `FeedInfoModel.chooseFolder(atPath:)` at once.
`PhoneFolderSheetModel` checks the parent's identity and the current choices again at Create, since a feed can take the same folder while the sheet is open.
`PhoneFeedFolderReply` holds the confirmation until both sheets have closed and retires it when the listener leaves the feed screen.

## Automatic feed alerts and notification taps
<!-- id: phone-news-delivery; keys: permission, receipts, opening a notification; src: TextMouth/Phone/PhoneFeedRefresh.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift -->

`PhoneFeedPermission` requests authorization only on enabling notifications and reads it again on activation.
With alerts or notifications enabled, `PhoneFeedRefresh` allows five seconds for sync receipts.
A foreground refresh continues after timeout, a background check waits for another run.
The wait cannot cancel a shared sync.
`PhoneFeedsHub` waits for a quiet interval after navigation, audio and results before presenting an alert.
In the background it flushes the store and excludes unsaved records before posting one notification.
A tap delivered by both delegates is handled once by request ID.
The destination holds the first feed's ID and, for one new item, its digest.
Opening waits for the store, resolves the current folder and opens only an item still new on a subscribed feed.

## Focus and announcements
<!-- id: phone-feeds-focus-announcements; keys: PhoneFeedFocusRequest, feedRowsChanged, PhoneFeedAnnouncements, opening, downloadFinished, downloadFailed, Back; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift -->

- A command that takes its row away (Delete Download, Move to Library…, Delete Episode…, Delete Feed…) records a `PhoneFeedFocusRequest` in `PhoneLibraryView`: the row, the row that takes its identity, and the rows as they were.
  Delete Download and Move to Library… turn a downloaded item's book row into the item's own (`PhoneFeedFocusRequest.following`).
  `feedRowsChanged(to:)` acts once the row is gone, sending focus to the successor, else the row after it, else before it (`PhoneListFocus.fallback`).
  A row still there, because the command was cancelled or changed only its words, keeps focus.
- Move to Library… changes the list while its sheet still covers it, where focus can't be sent, so its request waits (`awaitsSheet`, `PhoneFeedFocusRequest.resolution(in:)`).
  The root tells `PhoneFeedsHub` from the sheet's `onDismiss` (`moveToLibrarySheetClosed()`), and the hub tells every Library screen through `moveToLibrarySheetClosings`, with whether the sheet moved anything.
  The screen whose row asked then reads its rows again and sends focus; a cancelled sheet forgets the request (`afterSheetClosed(moved:)`).
  The wait is on the sheet's closing, never on a delay.
  The sheet's model hands what the move did to the hub (`ownerSaysAfterClosing`), which says it through `PhoneAnnouncer` a moment after that closing, so VoiceOver reads the row it landed on first; New Folder...'s sentence is still said as its own sheet closes.
- Opening a feed pushes its folder's screen, and Back returns focus to its row; a feed whose folder is gone says so (`FeedWording.folderMissing`).
- `PhoneFeedsHub.listen(to:)` hears the engine's events once, and `PhoneFeedAnnouncements.words(for:in:opening:)` says the end of a download the listener asked for, in the item row's words: "Downloaded" or "Download Failed" with the reason.
  The start is said by the command, so a download is spoken twice and no more.
  Nothing is said for a download the newest-N rule made, or for one Open asked for: `opening` holds those items, since the reader opening says their end.
- The Mac says neither, since a listener there sees the row change.

## The words that name this iPhone
<!-- id: phone-feeds-this-iphone; keys: ThisDevice, isPhone, this iPhone, this Mac, FeedDownloadProgressWording, Feed Downloads card; src: TextMouth/Models/FeedDownloadProgressWording.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouthProductionTests/PhoneFeedRowsTests.swift -->

A feed sentence that names the device says "this iPhone" on the iPhone and "this Mac" on the Mac, as `ThisDevice.isPhone` decides: a refresh, a search, or a download offline, a download waiting for a network without data limits or for room, and one with no room.
`FeedDownloadProgressWording.waits(_:isPhone:)` takes the flag so a test sets it; the Feed Downloads card at the top of the Library (`FeedDownloadProgressObserver`) is the Mac's section with its Cancel Feed Downloads.

## The refresh in the background
<!-- id: phone-feeds-background-refresh; keys: BGAppRefreshTask, PhoneFeedRefresh, refreshInBackground, cutShort, earliestBeginDate, fetch background mode, expiration; src: TextMouth/Phone/PhoneFeedRefresh.swift, TextMouth/Platform/iOS/Services/PhoneFeedRefreshTask.swift, TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedRefresher.swift, TextMouth/Platform/iOS/App/TextMouthAppDelegate.swift, TextMouthProductionTests/PhoneFeedRefreshTests.swift -->

- `PhoneFeedRefresh` is the plain half, which the Mac's test host runs with a stand-in scheduler and task.
  `request(interval:subscribedFeeds:now:)` makes the Mac's refresh interval the earliest start; no interval, or a library known to hold no subscribed feed, asks for nothing, and `schedule` then withdraws the request waiting.
  Feeds not read yet (`nil`, as at launch) ask all the same, so a launch never withdraws a request for want of knowing.
- `PhoneFeedBackgroundRefresh.install(on:)` registers the task's handler in `didFinishLaunching`, which Apple requires before launch ends, and asks at launch and at each move to the background.
  It registers nothing in a process hosting tests.
  The identifier is `PhoneFeedRefresh.taskIdentifier`, one of the plist's `BGTaskSchedulerPermittedIdentifiers`: the system raises an exception for one the plist does not name.
- One run (`run`) asks for the run after it, then awaits `FeedCenter.refreshInBackground()`.
  That waits for the engine's start, since the system may have launched the app for the task, and counts the launch's own refresh as the refresh when the settings ask for one; otherwise it is `refreshAll(origin: .scheduled)`.
- When the system says the time is up, the task is completed at once, on the system's thread (`PhoneFeedRefreshEnd`, told once), and `FeedRefresher.cutShort()` cancels each fetch under way and starts no further feed.
  A cancelled fetch of a refresh TextMouth made by itself reports `.skipped`, so nothing is recorded as a failure.
- Nothing is announced: `PhoneFeedAnnouncements.words` returns nil while the app is in the background.

## Downloads in the background session
<!-- id: phone-feeds-background-downloads; keys: FeedBackgroundTransfers, FeedEpisodeTransport, background URLSession, taskDescription, FeedBackgroundEvents, allowsCellularAccess, force quit, resume data; src: TextMouth/Services/Feeds/FeedBackgroundTransfers.swift, TextMouth/Services/Feeds/FeedBackgroundSession.swift, TextMouth/Services/Feeds/FeedBackgroundEvents.swift, TextMouth/Services/Feeds/FeedEpisodeTransport.swift, TextMouth/Services/Feeds/FeedNetwork+App.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift, TextMouthProductionTests/FeedBackgroundTransfersTests.swift, TextMouthProductionTests/FeedTransportDownloadTests.swift -->

- `FeedEpisodeTransportChoice.app` picks the session where the app's network is made: the background session on an iPhone, and the network's own on a Mac, in a process hosting tests, and in an interface test's app, since no stub protocol can answer a background session.
  The Mac's path is `FeedDownloadManager.Environment.transfers == nil`.
- `FeedDownloadManager` still downloads and imports one item at a time, through its one import path.
  It awaits `FeedEpisodeTransport.download`, tells the transport which episodes wait behind (`keep`), and says when a file is imported (`settled`).
- `FeedBackgroundTransfers` keeps, by item (`FeedTransferKey`), the task under way, the manager's wait, and a file that arrived while nobody waited.
  A task carries its item and who asked in its `taskDescription` (`FeedTransferName`), since a background session has one delegate and outlives the process.
  It starts up to `aheadLimit` (4, a guess) of the queue's files early, because the system puts off a transfer started from the background.
- The session's delegate moves a finished file into `MachineLocalPaths.feedArrivals` before its method returns, with a note of whose it is (`FeedTransferArrivals`), and tells the main actor.
  The import into the item's package follows through the manager, not inside the delegate's method, which could not reach the library on the main actor without blocking on it.
- A background session never asks about a redirect, so `FeedTransferArrivals.refusal(of:)` checks the final address instead and drops a file a server on the internet redirected into the listener's own network.
- After a launch, `activate(adopting:)` tells the manager the tasks still running, the files that arrived, and the transfers the system ended, whose resume data it saves where the manager reads it; `FeedDownloadManager.adoptTransfers()` asks for each again.
  The manager also keeps its list of downloads asked for current (`listPlace`), since iOS ends the app without a word.
- `FeedBackgroundEvents` keeps the handler of `handleEventsForBackgroundURLSession` and calls it on the main actor once `urlSessionDidFinishEvents` came and nothing is being imported, or after 20 seconds (a guess).
- Each new request sets `allowsCellularAccess` from `PhoneDefaults.downloadsFeedsOnCellular`; a task made from resume data keeps its first request's choice.
  `PhoneDefaults.setDownloadsFeedsOnCellular` writes through [the shared preference mechanism](state/preferences.md#how-a-stored-change-reaches-its-observers) so `FeedBackgroundTransfers` can restart transfers whose requests disagree with the switch.
  When cellular downloads are off, the system holds a download until Wi-Fi, so `PhoneFeedAnnouncements.waitsForWiFi(title:)` is said as the listener's own begins on a cellular path (`NetworkPathReport.usesCellular`).
  A download nobody asked for is refused before it is handed over on an expensive or constrained path (`NetworkReachability.latestPath`), since the system would hold it rather than fail it, and the manager's queue with it.
- Nothing here has run on an iPhone or against a real session: the tests drive `FeedBackgroundTransfers` over a stand-in session, and the delegate itself has no test.

## The debug-only stand-in server
<!-- id: phone-feeds-stand-in-server; keys: PhoneUITestFeedStub, TEXTMOUTH_UI_FEED_EPISODE, feeds.textmouth.test, atlas.xml, stub protocol, FeedNetworkRefusal; src: TextMouth/Platform/iOS/Services/PhoneUITestFeedStub.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Services/Feeds/FeedNetwork+App.swift, TextMouthiOSUITests/FeedUITests.swift -->

A UI test drives the app from another process, so the Mac's stub protocol (in the test target) cannot reach its sessions.
`PhoneUITestFeedStub` is a `URLProtocol` the app carries itself, compiled and installed (`FeedNetwork`) only in a debug build and only in a launch that asked for a sandbox (`PhoneLaunchRequest.sandboxVariable`); any other launch refuses every request (`FeedNetworkRefusal`).
- It answers `feeds.textmouth.test` alone: `https://feeds.textmouth.test/atlas.xml` is a small RSS feed, "The Tactile Atlas", with two episodes whose dates are fixed.
- `https://feeds.textmouth.test/audio/<name>.wav` serves the file the launch's `TEXTMOUTH_UI_FEED_EPISODE` names, whatever name is asked, a few kilobytes of silence the test wrote.
