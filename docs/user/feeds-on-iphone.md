# Feeds on the iPhone
<!-- id: feeds-on-iphone; keys: iPhone, podcast, Add Feed, Feeds section, Feed Info, Show Description, Feed Downloads, episode rows; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift -->

Part of [TextMouth's documentation](../../README.md).
The iPhone subscribes to podcasts and article feeds, lists their episodes and articles in the Library, downloads them, and plays them in the reader.
It uses the Mac's feed engine and the Mac's words, so [Podcasts and article feeds](feeds.md) says what each row, count, and command means; this page says where they are on the iPhone.
If you sync (see [Syncing on the iPhone](syncing-on-iphone.md)), feeds you subscribe to on the Mac arrive too, and each device keeps its own downloads.

## Subscribing
<!-- id: iphone-feeds-subscribing; keys: Add to Library, Add Feed, address, search, New Folder; src: TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneAddFeedSheet.swift, TextMouth/Phone/PhoneFolderSheetModel.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift -->

Choose Add to Library, then Add Feed….
The sheet closes and the Add Feed sheet opens, with focus on the address field.
Its order is its heading, Cancel, the address, Subscribe, the row naming the folder the feed's own folder goes in, and then the results of a search, each one element with its title and author.
It is the Mac's sheet, and the feed's folder goes in the folder the Library was showing when it can.
Open the folder row to choose another place or use New Folder... after Cancel in the list of places.
Give the folder a name and choose where to put it, leaving room for the feed's own folder inside.
Create returns you to Add Feed, where VoiceOver tells you which folder is selected.
Cancel New Folder leaves you in the list with your previous choice.
Once you create a folder it stays in the Library even if you cancel Add Feed.

## Feeds in the Library
<!-- id: iphone-feeds-library; keys: Feeds section, Library view, feed folder, episode rows, Back, Delete Download; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneLibraryChoices.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift -->

- A Feeds section lists each feed in one row, in the Mac's words: its title, Feed, its episodes counted, and its last check.
  The Library view sheet offers Feeds, and any view that lists feeds, once there is a feed.
- Opening a feed's row opens its folder, which lists its episodes or articles, newest first, under a heading that counts them, with a summary line after the last row; Back returns focus to the feed's row.
- Searching the Library by title also finds listed episodes and articles, downloaded or not, under their feed's title.
  One you moved to the Library is found once, as a book.
- An episode's row says its state in the Mac's words ("Not Downloaded", "Downloading", "Waiting to Download", "Download Failed", "In Library"), "Played" once you have heard it, and the place you stopped at; a downloaded one has its book's row.
  If you stopped on the Mac, the [place and bookmark count](feeds.md#a-feeds-folder-and-its-episodes) can reach the row while the iPhone still says "Not Downloaded".
  A double tap opens an episode in the reader, downloading it first when it isn't here; the reader opening says that download's end.
- Each row's commands are on VoiceOver's Actions rotor and in its context menu, under the Mac's names.
  - A feed offers Check Feed, Feed Settings…, Mark All Played, Unsubscribe, and Delete Feed….
    Unsubscribe… with an ellipsis [asks first](#feed-settings-and-show-description).
    While you are unsubscribed, Check Feed is gone and Resubscribe takes the place of Unsubscribe.
  - An episode offers Open, Mark Played or Mark Unplayed, Show Description…, and Delete Episode….
    A row that says Not Downloaded or Download Failed offers Download, one that says Downloading offers Cancel Download, and one that says Waiting to Download offers both.
    A downloaded episode's book row offers Move to Library… and Delete Download beside the book's own commands.
- On a downloaded episode's or article's row, Command-Delete on a keyboard deletes the download, and asks first while Confirm before removing a book is on, or the episode or article is open or playing.
  VoiceOver then goes to the episode's own row, and Delete Download names the key while a keyboard is connected.
- A command that takes its row away, Delete Download, Move to Library…, Delete Episode…, or Delete Feed…, leaves focus on the row now in its place: the row that took its identity, else the next row, else the one before.
- Show in Finder is the Mac's alone: the iPhone has no Finder, and a download is not a file the Files app shows.

## Book Settings for a feed's episode or article
<!-- id: iphone-feed-item-book-information; keys: Book Info, Move to Library, read-only; src: TextMouth/Phone/PhoneBookInfoSave.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Phone/PhoneReaderControls.swift -->

- Choose Book Settings on a downloaded episode's or article's row, or in the reader's Book Actions.
  It is [the sheet every book has](book-information.md), with the item's voice, speed, and pitch first.
- Its details come from the feed, under a line that says how Move to Library… makes the item a book you can edit.
  So there is no Edit Details…, and no switch to keep it on all devices.
- [Kept Copies](kept-copies.md) comes last, if TextMouth saved an earlier text.

## Move to Library
<!-- id: iphone-feeds-move-to-library; keys: Move to Library, keep an episode, In Library, Destination folder, New Folder; src: TextMouth/Phone/PhoneFeedRows.swift, TextMouth/Phone/PhoneFolderSheetModel.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderSheet.swift, TextMouth/Views/Feeds/MoveToLibrarySheet.swift, TextMouth/Platform/iOS/App/PhoneFeedPresentations.swift -->

Move to Library…, on a downloaded episode's or article's row, makes it a book of your library that stays when its feed's download rules or Delete Feed… would remove it ([Move to Library](feed-commands.md#move-to-library)).
- Its sheet is Move to Folder's: the heading, as in "Move “The Long Count” to Library", Cancel, Move, a line saying what moving does, the "Destination folder" row, and the New Folder row.
  Focus lands on the folder row, which starts at the folder you last moved books to.
- Move closes the sheet.
  Once it has closed, focus goes to the episode's row in the feed's folder, which now says In Library, and VoiceOver then says where the episode went and that its feed lists it In Library.
- Cancel closes the sheet and leaves focus where VoiceOver puts it.
- The reader's Book Actions offer it too.
  When the sheet closes, VoiceOver returns to Book Actions.
  Go Back to the Library and VoiceOver looks for the book or its entry in the feed among the rows showing.
- A move that fails keeps the sheet open and says why.

## Feed Settings and Show Description
<!-- id: iphone-feeds-info; keys: Feed Info, Show Description, description, Unsubscribe, Delete Feed, address, web site, web link; src: TextMouth/Platform/iOS/Views/Library/PhoneFolderSettingsSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedItemDescriptionSheet.swift, TextMouth/Views/Reader/FormattedNotesArea.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift -->

- Feed Settings… reads its title as a heading, Done, rows for the address, web site, author, items, last check, subscription date, and a warning for a plain-http address, then the description as formatted text.
- VoiceOver calls the "Downloads go to" row "Folder the feed's downloads go to".
  Choose a folder there to list the feed's episodes and articles in it, including those already downloaded.
  New Folder... in that list makes a folder and gives it to the feed as soon as you choose Create.
- Under the heading "This Feed's Settings" are the feed's two exceptions to [Settings for feeds](#settings-for-feeds), each begun by a switch that names the setting it follows, as in "Use the global setting (Every item listed, newest 5 downloaded)".
  While a switch is on, the feed's own controls after it are dimmed; turn it off to give the feed its own.
  - "List and download", a row that opens the three choices worded for this feed's episodes or articles, then "How many of the newest".
  - "Delete downloads after playing", a number of days, then the switch "Never delete played downloads".
  A [shorter wait before deleting downloads](feed-listening-and-settings.md#episodes-and-articles) takes effect when you leave Feed Settings or put the app in the background.
  A change of List and download is announced once it takes effect, ten seconds after the last change.
- After the feed's settings comes the heading "When an episode ends", with four rows, one of them read as selected: "Use the global setting (…)", which names the End of Book choice in Settings, "Play the episode below", "Play the episode above", and "Stop".
  It says "article" or "item" for a feed whose items are those.
  Then come the switches "Skip finished episodes" and "Download the next episode before this one ends".
  The second is dimmed, with a hint that says why, while the feed's episodes don't go on to another one, and keeps its value meanwhile.
  Each change is saved as you make it, and the Mac's "Open the next episode in" is not on the iPhone, which has one window.
  A feed's choice applies to its episodes when a book of the Reading List or a choice made for one book doesn't decide first; see [Listening on to the next episode](feed-listening-and-settings.md#listening-on-to-the-next-episode).
- The next switch gives the feed [a speed and pitch of its own](own-voice-and-speed.md), and for articles a voice.
- Last, in a group of their own, are Unsubscribe or Resubscribe and Delete Feed….
  Delete Feed… asks first, and so does Unsubscribe… when it would delete what the feed [kept for a removed download](feed-commands.md#a-feeds-commands), as on the Mac.
  VoiceOver says what each did, once any alert has closed.
- Closing a list of choices returns focus to the row that opened it.
- Show Description… reads the episode's title as a heading, Close, a line of its feed, date, and duration, and its text as formatted text, and then its web page.
  Focus starts on the text.
- The description and the text are formatted text, named "Description of" and the title, as the reader's is: one element to a paragraph, with the lists, emphasis, headings, and links the feed's description has.
  A link to a web or mail address is a link: a double tap asks "Open example.com in your browser?", with Cancel first and the default, and Open opens it in your browser or mail app.
  Ask before opening web links, under Reading in Settings, covers it (see [Web links in formatted text](reader-on-iphone.md#web-links-in-formatted-text)); a link has no touch-and-hold menu, so there is no Copy Link.
- VoiceOver stays where you moved it in the notes: it is not pulled back to the text.
  That is by the code and has not been tried on a phone.

## Downloads
<!-- id: iphone-feeds-downloads; keys: Feed Downloads, Cancel Feed Downloads, background, suspended, cellular, Wi-Fi, app switcher; src: TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Models/FeedDownloadProgressWording.swift, TextMouth/Services/Feeds/FeedBackgroundTransfers.swift -->

- An episode's download goes on with the screen locked or another app in front: iOS carries it, and wakes TextMouth to add the episode to its feed's folder.
  The few episodes next in line download at the same time, and each is added in its turn.
- Closing TextMouth from the app switcher stops every download; the next time you open TextMouth they start again, from where they stopped when the server allows.
- An episode uses cellular data only with Download on cellular on, in Settings; otherwise it waits for Wi-Fi.
  VoiceOver says so as the download begins, as in "A map you can touch waits for Wi-Fi: Download on cellular is off in Settings."; its row says "Downloading" meanwhile.
  The episodes TextMouth downloads by itself wait for a network without data limits, as on the Mac, and say so.
- An article's page is fetched while TextMouth is open.
- A Feed Downloads card at the top of the Library says how many are done and which is under way, with Cancel Feed Downloads after it.
  A download that waits says why in the Mac's words, naming this iPhone: for a network without data limits, or for room.
- VoiceOver says "Downloading" as a download you asked for starts and its result as it ends, as in "A map you can touch, Downloaded" or "Download Failed" with the reason.
  A download the newest-episodes rule made by itself says nothing, and nothing is said while TextMouth is in the background: the row says how a download ended when you next read it.
- All of this is by the code and Apple's documentation; none of it has been tried on an iPhone.

## Checking feeds in the background
<!-- id: iphone-feeds-background-refresh; keys: Background App Refresh, refresh interval, BGAppRefreshTask, Low Power Mode, iOS decides; src: TextMouth/Phone/PhoneFeedRefresh.swift, TextMouth/Platform/iOS/Services/PhoneFeedRefreshTask.swift, TextMouth/Services/Feeds/FeedCenter.swift -->

- TextMouth asks iOS for time to check every feed in the background, no sooner than the hours of "Refresh feeds every" after it last asked.
  iOS picks the moment, by how often you open TextMouth, the battery, and the network, so a check may come hours later, and never comes in Low Power Mode.
- With "Only at launch and when I ask" on, or no subscribed feed, TextMouth asks for none.
- With Background App Refresh off for TextMouth in the iPhone's own Settings, iOS gives no time at all, and the Feeds section says so, as it does in Low Power Mode.
- A check in the background says nothing aloud, and stops when iOS says its time is up; a feed it did not reach is checked the next time.
  It never uses a network with data limits, as the Mac's own checks never do.

## Settings for feeds
<!-- id: iphone-feeds-settings; keys: Feeds section, Download on cellular, Refresh feeds every, List and download, How many of the newest, Delete downloads after playing; src: TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Phone/PhoneSettingsWording.swift, TextMouth/Phone/PhoneDefaults.swift -->

In Settings after Transcription, the Feeds section begins with these controls.
- "Refresh every feed when TextMouth opens", a switch;
- "Refresh feeds every", a number of hours you swipe up or down to change, whose hint is "iOS refreshes no sooner than this, when it allows.", then the switch "Only at launch and when I ask", which dims the hours;
- "List and download", a row that says the choice in force and opens the Mac's three choices, then "How many of the newest", dimmed while downloads are by hand;
- "Delete downloads after playing", a number of days, then the switch "Never delete played downloads";
- a line saying that a feed can have its own List and download choice and its own days, in its Feed Settings;
- "Download on cellular", a switch, off until you turn it on, which is this iPhone's own and is not in config.json.
  Its hint says that it lets an episode you ask for download over cellular data, and that while it is off the episode waits for Wi-Fi, as the episodes TextMouth downloads by itself always do.
- The two switches for [new episodes and articles](#new-episodes-and-articles).

A change of List and download is announced once it takes effect, ten seconds after the last change, as on the Mac.
An ended episode's download goes once its days are over and you have [left its reader](feed-listening-and-settings.md#episodes-and-articles).
Choosing fewer days takes effect when you leave Settings or put the app in the background.
These settings are this iPhone's own: sync does not carry them, so the Mac's stay as they are.
A feed's own choices do sync and apply in place of these, and are changed in the feed's Feed Settings on either device.

The section ends with the commands on every feed, which the Mac has in its Library menu: Refresh All Feeds Now, Import OPML…, and Export OPML….

## New episodes and articles
<!-- id: iphone-feeds-new-arrivals; keys: alert, notification, new episodes, When New Episodes Arrive, Open Notification Settings, permission, FR99; src: TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Phone/PhoneFeedRefresh.swift -->

- In Settings under Feeds, two switches follow Download on cellular, both off at first and both about refreshes TextMouth makes by itself, at launch, on the interval, and in the background.
  - "Show an alert when a refresh brings new episodes" shows an alert that names each feed and what came, while TextMouth is in front.
  - "Allow notifications about new episodes while TextMouth is in the background" has a background refresh send one notification for the feeds that got new items.
- iOS asks permission for notifications only when you turn the second switch on, never in the background.
  If you say no, the switch is dimmed and VoiceOver reads it with "Notifications for TextMouth are off in iPhone Settings."; the button "Open Notification Settings" follows it and opens that page.
  When you come back to TextMouth, the switch reads iOS's permission again.
- While TextMouth is in front, the alert waits until you have left the reader, for a pause in playback, recording and your work with VoiceOver, and for the end of a password prompt.
  An episode that another device already announced is not announced again here, as sync allows; two devices that can't reach each other may both announce it.
- Tap a notification to go to the current folder of the first feed it names; while a book plays, TextMouth waits until you pause it.
  If it names just one item and that item is still new in a feed you follow, TextMouth opens it.
  Nothing is posted for a feed whose new items are not yet saved.
- A refresh you ask for, Refresh All Feeds Now or Check Feed, is answered by VoiceOver as described under Refreshing every feed.
- At launch, with either switch on, the check waits up to five seconds for sync, so that an episode another device announced isn't announced twice; with TextMouth on the screen it then goes on without the sync, so a slow sync does not cost the check; in the background it waits for the next run.

## Refreshing every feed
<!-- id: iphone-feeds-refresh-all; keys: Refresh All Feeds Now, Check Feed, Refreshing all feeds, nothing new, announcement; src: TextMouth/Platform/iOS/Views/Feeds/PhoneFeedCommandRows.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Phone/PhoneFeedAnnouncements.swift, TextMouth/Views/Feeds/FeedCommandRunner.swift -->

- Refresh All Feeds Now, in Settings under Feeds, checks every subscribed feed.
  VoiceOver says "Refreshing all feeds…" and, once done, what came, as in "Refreshed 3 feeds: 2 new episodes.", each once and after its own speech.
  The button is dimmed while the refresh runs and while there is no feed.
- Check Feed, on a feed's row, does the same for one feed.
- A refresh nobody asked for, at launch, on the interval, or in the background, says nothing aloud unless you turn on an alert or a notification (see [New episodes and articles](#new-episodes-and-articles)); the feeds' rows say what came when you next read them.

## Importing and exporting subscriptions
<!-- id: iphone-feeds-opml; keys: OPML, Import OPML, Export OPML, Import Subscriptions, Files app, subscriptions file; src: TextMouth/Platform/iOS/Views/Feeds/PhoneFeedCommandRows.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneOPMLImportSheet.swift, TextMouth/Views/Feeds/OPMLImportSheet.swift, TextMouth/Feeds/FeedOPML.swift -->

Both are in Settings under Feeds, and work as on the Mac ([Importing and exporting OPML](feeds.md#importing-and-exporting-opml)).
- Import OPML… opens the Files picker.
  Once you choose a file, the Import Subscriptions sheet opens: its heading, Cancel, a line naming the file and how many feeds it lists, the row for the folder the feeds' own folders go in, and Import.
  The folders in the file go inside the one you choose.
  To make a place for them, choose New Folder... in the list of folders, name it and choose Create.
  The row now names that folder, which stays in the Library even if you cancel the import.
  A feed you already subscribe to stays where it is.
  While it runs, a line says which feed it is subscribing to; when it ends, the sheet shows how it went, VoiceOver says it once, and Import has become Done, with focus still on it.
  Cancel stops an import after the feed it is on.
- A file that is no list of subscriptions, or can't be read, is an alert that says why.
- Export OPML… opens the Files exporter with the name "TextMouth Subscriptions.opml", and VoiceOver says how many subscriptions went into the file once it is saved.
  The file includes the folders that hold your feeds, as they're arranged in the library now.
  Feeds you unsubscribed from are left out and counted.
  With no subscription, an alert says so and no exporter opens.
- Closing the Import sheet returns focus to Import OPML….
- None of this has been tried on an iPhone: the file picker and exporter are the system's, and no test opens them.
